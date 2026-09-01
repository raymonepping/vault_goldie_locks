import { createHmac, randomBytes, randomUUID, timingSafeEqual } from "node:crypto";
import { VaultRequestError } from "./vault.js";

export const AIRLOCK_PREFIX = "changing-locks/static";

export function canonicalJson(value) {
  if (Array.isArray(value)) return `[${value.map(canonicalJson).join(",")}]`;
  if (value && typeof value === "object") {
    return `{${Object.keys(value).sort().map((key) => `${JSON.stringify(key)}:${canonicalJson(value[key])}`).join(",")}}`;
  }
  return JSON.stringify(value);
}

export function validateAirlockPath(path) {
  if (typeof path !== "string" || !path.startsWith(`${AIRLOCK_PREFIX}/`)) {
    throw new Error(`AirLock paths must be below ${AIRLOCK_PREFIX}/`);
  }
  if (path.includes("..") || path.includes("//") || !/^[a-zA-Z0-9/_-]+$/.test(path)) {
    throw new Error("AirLock path contains unsupported characters");
  }
  return path;
}

function digest(key, value) {
  return createHmac("sha256", key).update(canonicalJson(value)).digest();
}

function equalValues(key, left, right) {
  return timingSafeEqual(digest(key, left), digest(key, right));
}

function recoverableVersions(metadata) {
  return Object.entries(metadata.versions || {})
    .filter(([, version]) => !version.destroyed && !version.deletion_time)
    .map(([version]) => Number(version))
    .sort((a, b) => a - b);
}

async function metadataOrEmpty(client, path) {
  try {
    return await client.readKvMetadata(path);
  } catch (error) {
    if (error instanceof VaultRequestError && error.status === 404) {
      return { metadata: { current_version: 0, versions: {}, custom_metadata: null }, requestId: null };
    }
    throw error;
  }
}

async function listRecursive(client, prefix) {
  const paths = [];
  const pending = [prefix];
  while (pending.length) {
    const current = pending.pop();
    let listing;
    try {
      listing = await client.listKv(current);
    } catch (error) {
      if (error instanceof VaultRequestError && error.status === 404) continue;
      throw error;
    }
    for (const key of listing.keys) {
      if (key.endsWith("/")) pending.push(`${current}/${key.slice(0, -1)}`);
      else paths.push(validateAirlockPath(`${current}/${key}`));
    }
  }
  return paths.sort();
}

export class Airlock {
  constructor({ clients, onComplete = null }) {
    this.clients = clients;
    this.onComplete = onComplete;
    this.lastRun = null;
    this.running = false;
  }

  #direction(direction) {
    if (direction === "to-enterprise") {
      return {
        source: "oss",
        target: "enterprise",
        reader: this.clients.oss.reader,
        writer: this.clients.enterprise.writer,
        verifier: this.clients.enterprise.verifier,
      };
    }
    if (direction === "to-oss") {
      return {
        source: "enterprise",
        target: "oss",
        reader: this.clients.enterprise.reader,
        writer: this.clients.oss.writer,
        verifier: this.clients.oss.verifier,
      };
    }
    throw new Error("AirLock direction must be to-enterprise or to-oss");
  }

  async inventory(direction) {
    const context = this.#direction(direction);
    context.reader.activate();
    try {
      const paths = await listRecursive(context.reader, AIRLOCK_PREFIX);
      const inventory = [];
      for (const path of paths) {
        const { metadata } = await context.reader.readKvMetadata(path);
        inventory.push({
          path,
          currentVersion: metadata.current_version,
          recoverableVersions: recoverableVersions(metadata).length,
          customMetadataKeys: Object.keys(metadata.custom_metadata || {}).sort(),
        });
      }
      return { direction, source: context.source, target: context.target, paths: inventory };
    } finally {
      await context.reader.revokeSelf();
    }
  }

  async push({ direction, history = "current", paths = null }) {
    if (this.running) throw new Error("An AirLock transfer is already running");
    if (!["current", "all"].includes(history)) throw new Error("AirLock history must be current or all");
    this.running = true;
    const context = this.#direction(direction);
    const runId = randomUUID();
    const verificationKey = randomBytes(32);
    const startedAt = new Date().toISOString();
    for (const client of [context.reader, context.writer, context.verifier]) client.activate();
    try {
      const selectedPaths = paths === null
        ? await listRecursive(context.reader, AIRLOCK_PREFIX)
        : [...new Set(paths.map(validateAirlockPath))].sort();
      if (!selectedPaths.length) throw new Error("No AirLock KV paths were found");

      const evidence = [];
      let versionsWritten = 0;
      let versionsVerified = 0;
      let versionsSkipped = 0;

      for (const path of selectedPaths) {
        const sourceMetaResult = await context.reader.readKvMetadata(path);
        const sourceVersions = history === "all"
          ? recoverableVersions(sourceMetaResult.metadata)
          : [Number(sourceMetaResult.metadata.current_version)];
        if (!sourceVersions[0]) throw new Error(`Source path ${path} has no current value`);

        const destinationMetaResult = await metadataOrEmpty(context.verifier, path);
        const destinationVersions = recoverableVersions(destinationMetaResult.metadata);
        const sourceValues = [];
        const destinationValues = [];
        const sourceRequestIds = [sourceMetaResult.requestId].filter(Boolean);
        const destinationRequestIds = [destinationMetaResult.requestId].filter(Boolean);

        for (const version of sourceVersions) {
          const read = await context.reader.readKvVersion(path, version);
          sourceValues.push({ sourceVersion: version, data: read.data });
          if (read.requestId) sourceRequestIds.push(read.requestId);
        }
        for (const version of destinationVersions) {
          const read = await context.verifier.readKvVersion(path, version);
          destinationValues.push({ destinationVersion: version, data: read.data });
          if (read.requestId) destinationRequestIds.push(read.requestId);
        }

        if (history === "all" && destinationValues.length > sourceValues.length) {
          throw new Error(`Destination history for ${path} is longer than the source history`);
        }
        const prefixLength = history === "all" ? destinationValues.length : 0;
        if (history === "all") {
          for (let index = 0; index < prefixLength; index += 1) {
            if (!equalValues(verificationKey, sourceValues[index].data, destinationValues[index].data)) {
              throw new Error(`Destination history for ${path} diverges at position ${index + 1}`);
            }
            versionsSkipped += 1;
          }
        }

        let cas = Number(destinationMetaResult.metadata.current_version || 0);
        const toWrite = history === "all" ? sourceValues.slice(prefixLength) : sourceValues;
        const mappings = [];
        if (history === "all") {
          const metadataWrite = await context.writer.writeKvMetadata(path, {
            max_versions: Math.max(
              Number(sourceMetaResult.metadata.current_version || 0),
              Number(sourceMetaResult.metadata.max_versions || 0),
              Number(destinationMetaResult.metadata.current_version || 0),
            ),
            custom_metadata: sourceMetaResult.metadata.custom_metadata || {},
          });
          if (metadataWrite.requestId) destinationRequestIds.push(metadataWrite.requestId);
        }
        if (history === "current" && destinationValues.length) {
          const currentDestination = destinationValues.at(-1);
          if (equalValues(verificationKey, sourceValues[0].data, currentDestination.data)) {
            versionsSkipped += 1;
            mappings.push({ sourceVersion: sourceValues[0].sourceVersion, destinationVersion: currentDestination.destinationVersion, action: "matched" });
            toWrite.length = 0;
          }
        }

        for (const item of toWrite) {
          const write = await context.writer.writeKvVersion(path, item.data, cas);
          cas = Number(write.version);
          versionsWritten += 1;
          if (write.requestId) destinationRequestIds.push(write.requestId);
          const verified = await context.verifier.readKvVersion(path, cas);
          if (verified.requestId) destinationRequestIds.push(verified.requestId);
          if (!equalValues(verificationKey, item.data, verified.data)) {
            throw new Error(`AirLock verification failed for ${path} destination version ${cas}`);
          }
          versionsVerified += 1;
          mappings.push({ sourceVersion: item.sourceVersion, destinationVersion: cas, action: "written" });
        }

        evidence.push({
          path,
          sourceCurrentVersion: Number(sourceMetaResult.metadata.current_version),
          sourceVersions: sourceVersions.length,
          destinationVersionsBefore: destinationVersions.length,
          mappings,
          verified: true,
          sourceRequestIds,
          destinationRequestIds,
        });
      }

      const result = {
        runId,
        direction,
        source: context.source,
        target: context.target,
        history,
        startedAt,
        completedAt: new Date().toISOString(),
        paths: evidence.length,
        versionsWritten,
        versionsVerified,
        versionsSkipped,
        verified: true,
        inventory: evidence.map((item) => ({ path: item.path, currentVersion: item.sourceCurrentVersion })),
        evidence,
      };
      this.lastRun = result;
      if (this.onComplete) await this.onComplete(result);
      return result;
    } finally {
      verificationKey.fill(0);
      await Promise.allSettled([
        context.reader.revokeSelf(),
        context.writer.revokeSelf(),
        context.verifier.revokeSelf(),
      ]);
      this.running = false;
    }
  }

  status() {
    return { running: this.running, prefix: AIRLOCK_PREFIX, lastRun: this.lastRun };
  }

  async verifyProofFresh(direction, inventory = []) {
    const context = this.#direction(direction);
    context.reader.activate();
    try {
      for (const expected of inventory) {
        validateAirlockPath(expected.path);
        const { metadata } = await context.reader.readKvMetadata(expected.path);
        if (Number(metadata.current_version) !== Number(expected.currentVersion)) return false;
      }
      return inventory.length > 0;
    } finally {
      await context.reader.revokeSelf();
    }
  }
}
