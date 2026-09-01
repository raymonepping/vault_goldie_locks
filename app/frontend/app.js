const byId = (id) => document.getElementById(id);
let allItems = [];
let editingId = null;
let latestStatus = null;
let airlockInventoryDirection = null;
let airlockInventoryPaths = [];
let selectedAirlockPaths = new Set();
const proofStorageKeys = {
  "to-enterprise": "vault-goldie-locks.airlock-proof.to-enterprise",
  "to-oss": "vault-goldie-locks.airlock-proof.to-oss",
};
const selectedAirlockProofs = {
  "to-enterprise": sessionStorage.getItem(proofStorageKeys["to-enterprise"]),
  "to-oss": sessionStorage.getItem(proofStorageKeys["to-oss"]),
};

function selectAirlockProof(direction, runId) {
  selectedAirlockProofs[direction] = runId;
  if (runId) sessionStorage.setItem(proofStorageKeys[direction], runId);
  else sessionStorage.removeItem(proofStorageKeys[direction]);
}

function formatDate(value) {
  return value ? new Intl.DateTimeFormat(undefined, { dateStyle: "medium", timeStyle: "short" }).format(new Date(value)) : "—";
}

function formatTime(value = new Date()) {
  return new Intl.DateTimeFormat(undefined, { hour: "2-digit", minute: "2-digit", second: "2-digit" }).format(new Date(value));
}

function setMessage(message, kind = "good") {
  const element = byId("message");
  element.textContent = message;
  element.className = kind;
}

function addActivity(title, detail, kind = "normal") {
  const list = byId("activity-log");
  const item = document.createElement("li");
  item.className = kind;
  const dot = document.createElement("span");
  dot.className = "event-dot";
  const content = document.createElement("div");
  const strong = document.createElement("strong");
  strong.textContent = title;
  const small = document.createElement("small");
  small.textContent = `${detail} · ${formatTime()}`;
  content.append(strong, small);
  item.append(dot, content);
  list.prepend(item);
  while (list.children.length > 8) list.lastElementChild.remove();
}

function vaultDisplayName(authority) {
  return authority === "enterprise" ? "Vault Enterprise" : "Vault OSS";
}

function directionLabel(direction) {
  return direction === "to-oss" ? "Enterprise → OSS" : "OSS → Enterprise";
}

function renderAirlockInventory() {
  const body = byId("airlock-inventory");
  body.replaceChildren();
  if (!airlockInventoryPaths.length) {
    const row = document.createElement("tr");
    const cell = document.createElement("td");
    cell.colSpan = 4;
    cell.className = "airlock-empty";
    cell.textContent = airlockInventoryDirection ? "No allowlisted static KV paths found" : "No inventory loaded";
    row.append(cell);
    body.append(row);
    return;
  }
  for (const item of airlockInventoryPaths) {
    const row = document.createElement("tr");
    const selectCell = document.createElement("td");
    const checkbox = document.createElement("input");
    checkbox.type = "checkbox";
    checkbox.checked = selectedAirlockPaths.has(item.path);
    checkbox.setAttribute("aria-label", `Move ${item.path}`);
    checkbox.addEventListener("change", () => {
      if (checkbox.checked) selectedAirlockPaths.add(item.path);
      else selectedAirlockPaths.delete(item.path);
      byId("airlock-inventory-caption").textContent = `${directionLabel(airlockInventoryDirection)} · ${selectedAirlockPaths.size} of ${airlockInventoryPaths.length} paths selected · values hidden`;
    });
    selectCell.append(checkbox);
    const pathCell = document.createElement("td");
    pathCell.className = "mono";
    pathCell.textContent = item.path;
    const currentCell = document.createElement("td");
    currentCell.textContent = `v${item.currentVersion}`;
    const recoverableCell = document.createElement("td");
    recoverableCell.textContent = item.recoverableVersions;
    row.append(selectCell, pathCell, currentCell, recoverableCell);
    body.append(row);
  }
}

function mappingText(mappings = []) {
  if (!mappings.length) return "Already aligned";
  return mappings.map((item) => `v${item.sourceVersion} → v${item.destinationVersion} ${item.action}`).join(" · ");
}

function renderAirlock(status) {
  const proof = status.airlock?.proof;
  const direction = airlockInventoryDirection || status.migration.direction || "to-enterprise";
  const source = direction === "to-oss" ? "enterprise" : "oss";
  const target = direction === "to-oss" ? "oss" : "enterprise";
  byId("airlock-source").textContent = vaultDisplayName(source);
  byId("airlock-target").textContent = vaultDisplayName(target);
  byId("airlock-source-namespace").textContent = source === "enterprise" ? "app-production/ · secret/" : "root · secret/";
  byId("airlock-target-namespace").textContent = target === "enterprise" ? "app-production/ · secret/" : "root · secret/";
  byId("airlock-service-state").textContent = status.airlock?.running ? "ISOLATED · RUNNING" : "ISOLATED · READY";

  const proofStatus = byId("airlock-proof-status");
  proofStatus.textContent = proof?.verified ? "VERIFIED" : "AWAITING RUN";
  proofStatus.classList.toggle("verified", Boolean(proof?.verified));
  byId("airlock-run-id").textContent = proof?.runId || "—";
  byId("airlock-proof-direction").textContent = proof ? directionLabel(proof.direction) : "—";
  byId("airlock-proof-history").textContent = proof?.history === "all" ? "All recoverable versions" : proof?.history === "current" ? "Current version" : "—";
  byId("airlock-proof-completed").textContent = proof?.completedAt ? formatDate(proof.completedAt) : "—";
  byId("airlock-proof-versions").textContent = proof ? `${proof.versionsWritten} written · ${proof.versionsSkipped} matched` : "—";
  const proofTarget = proof ? (proof.direction === "to-oss" ? "OSS" : "Enterprise") : null;
  byId("airlock-proof-artifact").textContent = proof ? `${proofTarget} · proof/${proof.runId}` : "destination proof/<runId>";

  const selectButton = byId("select-airlock-proof");
  const selected = Boolean(proof?.runId && selectedAirlockProofs[proof.direction] === proof.runId);
  const needsSelection = Boolean(proof?.verified && !selected);
  selectButton.disabled = !proof?.verified;
  selectButton.classList.toggle("attention", needsSelection);
  selectButton.classList.toggle("selected", selected);
  document.querySelector(".airlock-proof-panel").classList.toggle("needs-selection", needsSelection);
  selectButton.setAttribute("aria-pressed", String(selected));
  selectButton.textContent = selected ? "Selected for KV cutover ✓" : proofTarget ? `Select proof for ${proofTarget} KV cutover` : "Select verified proof for KV cutover";
  byId("airlock-proof-selection").textContent = selected
    ? `Exact runId confirmed for ${directionLabel(proof.direction)}. Server freshness checks still apply.`
    : proof?.verified
      ? "Verified evidence is available. Explicitly select this exact runId to unlock KV cutover."
      : "Run AirLock, then explicitly select its exact proof before moving KV authority.";

  const mappingsBody = byId("airlock-mappings");
  mappingsBody.replaceChildren();
  if (!proof?.evidence?.length) {
    const row = document.createElement("tr");
    const cell = document.createElement("td");
    cell.colSpan = 4;
    cell.className = "airlock-empty";
    cell.textContent = "A successful transfer will show value-free version evidence here.";
    row.append(cell);
    mappingsBody.append(row);
    byId("airlock-mapping-summary").textContent = "No transfer evidence yet";
    return;
  }
  for (const item of proof.evidence) {
    const row = document.createElement("tr");
    const pathCell = document.createElement("td");
    pathCell.className = "mono";
    pathCell.textContent = item.path;
    const sourceCell = document.createElement("td");
    sourceCell.textContent = `${item.sourceVersions} recoverable · current v${item.sourceCurrentVersion}`;
    const mappingCell = document.createElement("td");
    mappingCell.textContent = mappingText(item.mappings);
    const resultCell = document.createElement("td");
    resultCell.textContent = item.verified ? "Verified" : "Failed";
    row.append(pathCell, sourceCell, mappingCell, resultCell);
    mappingsBody.append(row);
  }
  byId("airlock-mapping-summary").textContent = `${proof.paths} paths · ${proof.versionsVerified ?? 0} read-back checks · no values exposed`;
}

async function api(path, options = {}) {
  const response = await fetch(path, {
    ...options,
    headers: { "content-type": "application/json", ...(options.headers || {}) },
  });
  const payload = await response.json();
  if (!response.ok) throw new Error(payload.error || `Request failed (${response.status})`);
  return payload;
}

async function loadStatus() {
  const status = await api("/api/status");
  latestStatus = status;
  const { metrics } = status;
  const availability = metrics.requests ? ((metrics.requests - metrics.errors) / metrics.requests) * 100 : 100;
  byId("active-vault").textContent = status.app.activeVault;
  byId("shell-trust-plane").textContent = status.migration?.complete
    ? `${status.app.activeVault.toUpperCase()} · portable`
    : `${status.app.activeVault.toUpperCase()} · migrating`;
  byId("pki-authority").textContent = status.pki.source === "vault-ent" ? "Enterprise · app-production/" : "Vault OSS · root";
  byId("pki-issuer").textContent = status.pki.issuer.replaceAll("\n", " · ");
  byId("pki-expiry").textContent = formatDate(status.pki.validTo);
  byId("pki-generation").textContent = status.pki.generation;
  byId("db-identity").textContent = status.database.activeIdentity;
  byId("db-expiry").textContent = formatDate(status.database.leaseExpiresAt);
  byId("db-revoked").textContent = status.database.previousRevokedIdentity || "None yet";
  byId("db-authority").textContent = status.database.source === "vault-ent" ? "Enterprise · app-production/" : "Vault OSS · root";
  byId("transit-key").textContent = status.transit.key;
  byId("transit-authority").textContent = status.transit.source === "vault-ent" ? "Enterprise · app-production/" : "Vault OSS · root";
  byId("transit-count").textContent = status.transit.ossEncryptedRecords;
  byId("availability").textContent = `${availability.toFixed(availability === 100 ? 0 : 2)}%`;
  byId("metric-requests").textContent = metrics.requests;
  byId("metric-errors").textContent = metrics.errors;
  byId("metric-rotations").textContent = metrics.databaseRotations;
  byId("metric-reloads").textContent = metrics.certificateReloads;
  byId("metric-transit").textContent = metrics.transitEncryptions + metrics.transitDecryptions;
  byId("request-metrics").textContent = `Requests ${metrics.requests} · Errors ${metrics.errors} · DB rotations ${metrics.databaseRotations} · TLS reloads ${metrics.certificateReloads}`;
  byId("last-sync").textContent = `Last sync ${formatTime()}`;
  byId("session-state").textContent = "Operational";
  byId("backend-started").textContent = `Backend start ${formatDate(metrics.startedAt)}`;
  const enterprise = status.trustPlanes?.enterprise;
  byId("enterprise-state").textContent = enterprise?.connected ? "READY" : "UNAVAILABLE";
  byId("enterprise-state").classList.toggle("bad", !enterprise?.connected);
  byId("enterprise-namespace").textContent = `${enterprise?.namespace || "app-production"}/`;
  byId("enterprise-auth").textContent = enterprise?.disabled
    ? "AppRole · app client inactive"
    : enterprise?.authenticated ? "AppRole · authenticated" : "AppRole · pending";
  byId("enterprise-environment").textContent = enterprise?.environment || "Awaiting validation";
  renderMigration(status);
  return status;
}

function renderMigration(status) {
  const migration = status.migration;
  if (!migration) return;
  const ossCount = status.transit.ossEncryptedRecords;
  const enterpriseCount = status.transit.enterpriseEncryptedRecords;
  const airlockProof = status.airlock?.proof;
  const forwardAirlockComplete = airlockProof?.verified && airlockProof.direction === "to-enterprise";
  const reverseAirlockComplete = airlockProof?.verified && airlockProof.direction === "to-oss";
  byId("oss-record-count").textContent = ossCount;
  byId("legacy-record-count").textContent = ossCount;
  byId("enterprise-record-count").textContent = enterpriseCount;
  byId("reverse-oss-count").textContent = ossCount;
  byId("reverse-enterprise-count").textContent = enterpriseCount;
  byId("oss-role").textContent = migration.ossRetired ? "Runtime route closed" : migration.ossComplete ? "Current authority" : "Migration source";
  byId("oss-migration-state").textContent = migration.ossRetired ? "RETIRED" : migration.ossComplete ? "ACTIVE" : migration.enterpriseComplete ? "LEGACY" : "MIGRATING";
  byId("enterprise-state").textContent = migration.enterpriseClientDisabled
    ? "AVAILABLE"
    : migration.enterpriseComplete ? "ACTIVE" : status.trustPlanes.enterprise.connected ? "READY" : "UNAVAILABLE";

  const forwardCompleted = {
    pki: migration.pki === "enterprise",
    database: migration.database === "enterprise",
    transit: migration.transitWrites === "enterprise",
    records: migration.transitWrites === "enterprise" && ossCount === 0,
    airlock: forwardAirlockComplete,
    kv: migration.kv === "enterprise",
    retire: migration.ossRetired,
  };
  const forwardEnabled = {
    pki: status.trustPlanes.enterprise.connected,
    database: forwardCompleted.pki,
    transit: forwardCompleted.database,
    records: forwardCompleted.transit && ossCount > 0,
    airlock: forwardCompleted.records,
    kv: forwardCompleted.airlock && selectedAirlockProofs["to-enterprise"] === airlockProof?.runId,
    retire: migration.canRetireOss,
  };
  for (const [step, done] of Object.entries(forwardCompleted)) {
    const row = document.querySelector(`[data-migration-step="${step}"]`);
    const button = row.querySelector("button");
    row.classList.toggle("complete", done);
    row.querySelector("em").textContent = done ? "Complete" : forwardEnabled[step] ? "Ready" : "Blocked";
    button.disabled = done || !forwardEnabled[step];
  }
  const forwardKvRow = document.querySelector('[data-migration-step="kv"]');
  const forwardNeedsProofSelection = forwardCompleted.airlock && !forwardCompleted.kv
    && selectedAirlockProofs["to-enterprise"] !== airlockProof?.runId;
  forwardKvRow.classList.toggle("needs-confirmation", forwardNeedsProofSelection);
  if (forwardNeedsProofSelection) forwardKvRow.querySelector("em").textContent = "Select proof above";
  byId("forward-kv-gate").textContent = forwardCompleted.kv
    ? "Enterprise KV is active and bound to the verified AirLock transfer."
    : forwardNeedsProofSelection
      ? `Transfer verified. Select proof ${airlockProof.runId} in the AirLock receipt above to unlock this action.`
      : forwardEnabled.kv
        ? `Exact proof ${airlockProof.runId} selected; backend freshness validation will run at cutover.`
        : "Activate Enterprise KV only after AirLock completes and its exact proof is selected.";
  byId("forward-airlock-proof").textContent = forwardAirlockComplete
    ? `${airlockProof.paths} paths · ${airlockProof.versionsWritten} written · ${airlockProof.versionsSkipped} matched · ${airlockProof.history}`
    : "Move selected values in volatile memory with separate read, write, and verification identities.";

  const reverseCompleted = {
    prepare: !migration.ossRetired && migration.direction === "to-oss",
    pki: migration.pki === "oss" && migration.direction === "to-oss",
    database: migration.database === "oss" && migration.direction === "to-oss",
    transit: migration.transitWrites === "oss" && migration.direction === "to-oss",
    records: migration.transitWrites === "oss" && enterpriseCount === 0 && migration.direction === "to-oss",
    airlock: reverseAirlockComplete,
    kv: migration.kv === "oss" && migration.direction === "to-oss",
    disconnect: migration.enterpriseClientDisabled,
  };
  const reverseEnabled = {
    prepare: migration.enterpriseComplete && migration.ossRetired,
    pki: reverseCompleted.prepare,
    database: reverseCompleted.pki,
    transit: reverseCompleted.database,
    records: reverseCompleted.transit && enterpriseCount > 0,
    airlock: reverseCompleted.records,
    kv: reverseCompleted.airlock && selectedAirlockProofs["to-oss"] === airlockProof?.runId,
    disconnect: migration.canDisableEnterpriseClient,
  };
  for (const [step, done] of Object.entries(reverseCompleted)) {
    const row = document.querySelector(`[data-reverse-step="${step}"]`);
    const button = row.querySelector("button");
    row.classList.toggle("complete", done);
    row.querySelector("em").textContent = done ? "Complete" : reverseEnabled[step] ? "Ready" : "Blocked";
    button.disabled = done || !reverseEnabled[step];
  }
  const reverseKvRow = document.querySelector('[data-reverse-step="kv"]');
  const reverseNeedsProofSelection = reverseCompleted.airlock && !reverseCompleted.kv
    && selectedAirlockProofs["to-oss"] !== airlockProof?.runId;
  reverseKvRow.classList.toggle("needs-confirmation", reverseNeedsProofSelection);
  if (reverseNeedsProofSelection) reverseKvRow.querySelector("em").textContent = "Select proof above";
  byId("reverse-kv-gate").textContent = reverseCompleted.kv
    ? "OSS KV is active and bound to the verified reverse transfer."
    : reverseNeedsProofSelection
      ? `Reverse transfer verified. Select proof ${airlockProof.runId} above to unlock this action.`
      : reverseEnabled.kv
        ? `Exact proof ${airlockProof.runId} selected; backend freshness validation will run at cutover.`
        : "Activate OSS KV only after reverse AirLock completes and its exact proof is selected.";
  byId("reverse-airlock-proof").textContent = reverseAirlockComplete
    ? `${airlockProof.paths} paths · ${airlockProof.versionsWritten} written · ${airlockProof.versionsSkipped} matched · ${airlockProof.history}`
    : "Return static values through the same memory-only, independently verified boundary.";

  const authority = migration.enterpriseComplete ? "Enterprise active" : migration.ossComplete ? "OSS active" : "Cutover in progress";
  byId("migration-summary").textContent = `${authority} · ${ossCount} OSS / ${enterpriseCount} ENT`;
  renderAirlock(status);
}

function renderItems() {
  const query = byId("record-search").value.trim().toLowerCase();
  const encryptedOnly = byId("encrypted-only").checked;
  const items = allItems.filter((item) => {
    const matchesQuery = !query || item.name.toLowerCase().includes(query) || (item.value || "").toLowerCase().includes(query);
    return matchesQuery && (!encryptedOnly || Boolean(item.encryption));
  });
  const container = byId("items");
  container.replaceChildren();
  byId("record-count").textContent = items.length;
  if (!items.length) {
    container.innerHTML = '<p class="empty">No matching records.</p>';
    return;
  }
  for (const item of items) {
    const article = document.createElement("article");
    article.className = "item";
    const title = document.createElement("strong");
    title.textContent = item.name;
    const value = document.createElement("p");
    value.textContent = item.value ?? "Baseline record—not encrypted yet";
    const proof = document.createElement("small");
    proof.textContent = item.encryption ? `${item.encryption.source} · key v${item.encryption.keyVersion}` : "Unencrypted seed row";
    const actions = document.createElement("div");
    actions.className = "item-actions";
    const edit = document.createElement("button");
    edit.className = "quiet edit";
    edit.textContent = "Edit";
    edit.addEventListener("click", () => beginEdit(item));
    const remove = document.createElement("button");
    remove.className = "delete";
    remove.textContent = "Delete";
    remove.addEventListener("click", () => deleteItem(item.id));
    actions.append(edit, remove);
    article.append(title, value, proof, actions);
    container.append(article);
  }
}

async function loadItems() {
  const payload = await api("/api/items");
  allItems = payload.items;
  renderItems();
}

async function refresh({ announce = false } = {}) {
  try {
    await Promise.all([loadStatus(), loadItems()]);
    setMessage("Trust plane operational");
    if (announce) addActivity("State refreshed", "Vault, database, PKI and records synchronized");
  } catch (error) {
    byId("session-state").textContent = "Degraded";
    setMessage(error.message, "bad");
  }
}

function resetEditor() {
  editingId = null;
  byId("item-form").reset();
  byId("form-title").textContent = "Put something in the vault";
  byId("submit-label").textContent = "Encrypt & store";
  byId("cancel-edit").classList.add("hidden");
}

function beginEdit(item) {
  editingId = item.id;
  byId("item-name").value = item.name;
  byId("item-value").value = item.value || "";
  byId("form-title").textContent = "Edit protected record";
  byId("submit-label").textContent = "Re-encrypt & update";
  byId("cancel-edit").classList.remove("hidden");
  byId("item-name").focus();
  document.querySelector(".composer").scrollIntoView({ behavior: "smooth", block: "center" });
}

async function deleteItem(id) {
  const item = allItems.find((candidate) => String(candidate.id) === String(id));
  try {
    await api(`/api/items/${id}`, { method: "DELETE" });
    addActivity("Record deleted", item?.name || `Record ${id}`, "warning");
    setMessage("Record deleted");
    if (String(editingId) === String(id)) resetEditor();
    await refresh();
  } catch (error) { setMessage(error.message, "bad"); }
}

byId("item-form").addEventListener("submit", async (event) => {
  event.preventDefault();
  const button = event.submitter;
  button.disabled = true;
  const name = byId("item-name").value;
  const isEdit = editingId !== null;
  try {
    await api(isEdit ? `/api/items/${editingId}` : "/api/items", {
      method: isEdit ? "PUT" : "POST",
      body: JSON.stringify({ name, value: byId("item-value").value }),
    });
    addActivity(isEdit ? "Record re-encrypted" : "Record encrypted", `${name} stored through Transit`, "success");
    setMessage(isEdit ? "Record updated with new ciphertext" : "Encrypted through Transit and stored");
    resetEditor();
    await refresh();
  } catch (error) { setMessage(error.message, "bad"); }
  finally { button.disabled = false; }
});

byId("sample-item").addEventListener("click", () => {
  const suffix = Math.floor(1000 + Math.random() * 9000);
  byId("item-name").value = `Customer ${suffix}`;
  byId("item-value").value = `goldie-locks-secret-${crypto.randomUUID().slice(0, 8)}`;
  byId("item-name").focus();
  addActivity("Example generated", "Ready for Transit encryption");
});
byId("cancel-edit").addEventListener("click", resetEditor);

byId("record-search").addEventListener("input", renderItems);
byId("encrypted-only").addEventListener("change", renderItems);

document.querySelector('[data-action="rotate-database"]').addEventListener("click", async (event) => {
  event.target.disabled = true;
  setMessage("Opening a new pool, draining the old pool…");
  try {
    const result = await api("/api/actions/rotate-database", { method: "POST", body: "{}" });
    addActivity("Database identity rotated", `${result.database.previousRevokedIdentity} revoked`, "success");
    setMessage("Database identity rotated; old lease revoked");
    await refresh();
  } catch (error) { setMessage(error.message, "bad"); }
  finally { event.target.disabled = false; }
});

document.querySelector('[data-action="renew-certificate"]').addEventListener("click", async (event) => {
  event.target.disabled = true;
  try {
    const result = await api("/api/actions/renew-certificate", { method: "POST", body: "{}" });
    addActivity("TLS context reloaded", `Certificate generation ${result.pki.generation}`, "success");
    setMessage("TLS context reloaded without restarting the backend");
    await refresh();
  } catch (error) { setMessage(error.message, "bad"); }
  finally { event.target.disabled = false; }
});

document.querySelector('[data-action="test-transit"]').addEventListener("click", async (event) => {
  event.target.disabled = true;
  try {
    const result = await api("/api/actions/test-transit", { method: "POST", body: "{}" });
    byId("transit-proof").textContent = `${formatTime(result.testedAt)} · v${result.keyVersion}`;
    addActivity("Transit round-trip verified", `${result.source} key v${result.keyVersion}`, "success");
    setMessage("Ephemeral encrypt/decrypt proof passed; nothing persisted");
    await loadStatus();
  } catch (error) { setMessage(error.message, "bad"); }
  finally { event.target.disabled = false; }
});

document.querySelector('[data-action="validate-enterprise"]').addEventListener("click", async (event) => {
  event.target.disabled = true;
  setMessage("Validating Enterprise namespace authentication…");
  try {
    const result = await api("/api/actions/validate-enterprise", { method: "POST", body: "{}" });
    addActivity("Enterprise target validated", `${result.enterprise.namespace}/ · namespace-scoped AppRole`, "success");
    setMessage("Enterprise target connected and available for migration");
    await loadStatus();
  } catch (error) { setMessage(error.message, "bad"); }
  finally { event.target.disabled = false; }
});

document.querySelectorAll("[data-airlock-inventory]").forEach((button) => {
  button.addEventListener("click", async () => {
    const direction = button.dataset.airlockInventory;
    button.disabled = true;
    setMessage(`Inspecting value-free ${directionLabel(direction)} inventory…`);
    try {
      const result = await api(`/api/airlock/inventory?direction=${encodeURIComponent(direction)}`);
      airlockInventoryDirection = result.direction;
      airlockInventoryPaths = result.paths || [];
      selectedAirlockPaths = new Set(airlockInventoryPaths.map((item) => item.path));
      renderAirlockInventory();
      byId("airlock-inventory-caption").textContent = `${directionLabel(direction)} · ${selectedAirlockPaths.size} of ${airlockInventoryPaths.length} paths selected · values hidden`;
      if (latestStatus) renderAirlock(latestStatus);
      addActivity("AirLock inventory inspected", `${directionLabel(direction)} · ${airlockInventoryPaths.length} value-free paths`, "success");
      setMessage(`AirLock inventory ready; ${airlockInventoryPaths.length} paths selected`);
    } catch (error) {
      setMessage(error.message, "bad");
      addActivity("AirLock inventory failed", `${directionLabel(direction)} · ${error.message}`, "warning");
    } finally {
      button.disabled = false;
    }
  });
});

byId("select-airlock-proof").addEventListener("click", () => {
  const proof = latestStatus?.airlock?.proof;
  if (!proof?.verified) return;
  const alreadySelected = selectedAirlockProofs[proof.direction] === proof.runId;
  selectAirlockProof(proof.direction, alreadySelected ? null : proof.runId);
  renderMigration(latestStatus);
  if (alreadySelected) {
    setMessage("AirLock proof selection cleared");
  } else {
    setMessage(`Exact AirLock proof selected for ${directionLabel(proof.direction)} KV cutover`);
    addActivity("Immutable AirLock proof selected", `${proof.runId} · server freshness check required`, "success");
  }
});

function airlockPushBody(direction, historyId) {
  const body = { direction, history: byId(historyId).value };
  if (airlockInventoryDirection === direction) {
    if (!selectedAirlockPaths.size) throw new Error("Select at least one AirLock inventory path");
    body.paths = [...selectedAirlockPaths].sort();
  }
  return JSON.stringify(body);
}

const migrationActions = {
  pki: { path: "/api/migration/cutover-pki", working: "Issuing and hot-reloading the Enterprise certificate…", done: "PKI now issued by Enterprise" },
  database: { path: "/api/migration/cutover-database", working: "Validating Enterprise credentials and swapping pools…", done: "Database pool moved; OSS lease revoked" },
  transit: { path: "/api/migration/cutover-transit", working: "Switching all new encryption writes to Enterprise…", done: "New Transit writes now use Enterprise" },
  records: { path: "/api/migration/migrate-records", working: "Decrypting through OSS and re-encrypting through Enterprise in memory…", done: "Protected-record migration batch completed", body: JSON.stringify({ batchSize: 25 }) },
  airlock: { path: "/api/airlock/push", working: "Moving static KV values through the memory-only AirLock…", done: "Static KV state verified on Enterprise" },
  kv: { path: "/api/migration/cutover-kv", working: "Activating Enterprise KV application configuration…", done: "KV authority moved to app-production/" },
  retire: { path: "/api/migration/retire-oss", working: "Closing the runtime OSS route after final gates…", done: "OSS application route retired" },
};

document.querySelectorAll("[data-migration-action]").forEach((button) => {
  button.addEventListener("click", async () => {
    const step = button.dataset.migrationAction;
    const action = migrationActions[step];
    button.disabled = true;
    setMessage(action.working);
    try {
      const body = step === "airlock"
        ? airlockPushBody("to-enterprise", "forward-airlock-history")
        : step === "kv"
          ? JSON.stringify({ airlockRunId: selectedAirlockProofs["to-enterprise"] })
        : action.body || "{}";
      const result = await api(action.path, { method: "POST", body });
      const detail = step === "records"
        ? `${result.migrated} records moved; ${result.counts.oss_encrypted} legacy remain`
        : step === "airlock"
          ? `${result.paths} paths · ${result.versionsWritten} versions written · ${result.versionsSkipped} matched`
        : "Portable state mirrored to both Vaults";
      if (step === "airlock") {
        selectAirlockProof("to-enterprise", null);
        airlockInventoryDirection = "to-enterprise";
      }
      addActivity(action.done, detail, "success");
      setMessage(action.done);
      await refresh();
    } catch (error) {
      setMessage(error.message, "bad");
      addActivity("Cutover step failed", `${step} · ${error.message}`, "warning");
      await loadStatus().catch(() => {});
    }
  });
});

const reverseActions = {
  prepare: { path: "/api/migration/reverse/reactivate-oss", working: "Authenticating OSS and mirroring portable control state…", done: "OSS target reactivated" },
  pki: { path: "/api/migration/reverse/cutover-pki", working: "Issuing and hot-reloading the OSS certificate…", done: "PKI returned to OSS" },
  database: { path: "/api/migration/reverse/cutover-database", working: "Validating OSS credentials and draining the Enterprise pool…", done: "Database pool returned to OSS" },
  transit: { path: "/api/migration/reverse/cutover-transit", working: "Switching all new encryption writes back to OSS…", done: "New Transit writes now use OSS" },
  records: { path: "/api/migration/reverse/migrate-records", working: "Decrypting through Enterprise and re-encrypting through OSS in memory…", done: "Reverse record batch completed", body: JSON.stringify({ batchSize: 25 }) },
  airlock: { path: "/api/airlock/push", working: "Returning static KV values through the memory-only AirLock…", done: "Static KV state verified on OSS" },
  kv: { path: "/api/migration/reverse/cutover-kv", working: "Restoring OSS KV application configuration…", done: "KV authority returned to OSS" },
  disconnect: { path: "/api/migration/reverse/disable-enterprise-client", working: "Deactivating only this application's Enterprise client…", done: "Enterprise app client deactivated; Vault Enterprise remains available" },
};

document.querySelectorAll("[data-reverse-action]").forEach((button) => {
  button.addEventListener("click", async () => {
    const step = button.dataset.reverseAction;
    const action = reverseActions[step];
    button.disabled = true;
    setMessage(action.working);
    try {
      const body = step === "airlock"
        ? airlockPushBody("to-oss", "reverse-airlock-history")
        : step === "kv"
          ? JSON.stringify({ airlockRunId: selectedAirlockProofs["to-oss"] })
        : action.body || "{}";
      const result = await api(action.path, { method: "POST", body });
      const detail = step === "records"
        ? `${result.migrated} records reversed; ${result.counts.enterprise_encrypted} Enterprise remain`
        : step === "airlock"
          ? `${result.paths} paths · ${result.versionsWritten} versions written · ${result.versionsSkipped} matched`
        : "Portable state mirrored to both Vaults";
      if (step === "airlock") {
        selectAirlockProof("to-oss", null);
        airlockInventoryDirection = "to-oss";
      }
      addActivity(action.done, detail, "success");
      setMessage(action.done);
      await refresh();
    } catch (error) {
      setMessage(error.message, "bad");
      addActivity("Reverse cutover failed", `${step} · ${error.message}`, "warning");
      await loadStatus().catch(() => {});
    }
  });
});

byId("refresh").addEventListener("click", () => refresh({ announce: true }));
byId("clear-activity").addEventListener("click", () => byId("activity-log").replaceChildren());

const sectionLinks = [...document.querySelectorAll('.site-nav a[href^="#"]')];
const viewCopy = {
  locks: {
    eyebrow: "Focused workspace · Trust controls",
    title: "The three locks",
    description: "Issue and reload PKI material, rotate the leased database identity, and prove Transit encryption independently.",
  },
  records: {
    eyebrow: "Focused workspace · Application data",
    title: "Protected records",
    description: "Create, search, edit, re-encrypt, and delete application records while Vault keeps plaintext out of PostgreSQL.",
  },
  activity: {
    eyebrow: "Focused workspace · Operational proof",
    title: "Operator activity",
    description: "Follow this browser session's trust actions alongside the live backend counters and availability state.",
  },
  migration: {
    eyebrow: "Focused workspace · Controlled cutover",
    title: "Move the locks",
    description: "Move every trust primitive in either direction, with mirrored control state and ciphertext migration proving there is no Vault lock-in.",
  },
};

function routeView({ smooth = false } = {}) {
  const requested = window.location.hash.slice(1);
  const view = requested in viewCopy ? requested : "overview";
  document.body.dataset.view = view;
  sectionLinks.forEach((link) => link.classList.toggle("active", link.getAttribute("href") === `#${view}`));
  const heading = byId("view-heading");
  if (view === "overview") {
    heading.classList.add("hidden");
  } else {
    byId("view-eyebrow").textContent = viewCopy[view].eyebrow;
    byId("view-title").textContent = viewCopy[view].title;
    byId("view-description").textContent = viewCopy[view].description;
    heading.classList.remove("hidden");
  }
  window.scrollTo({ top: 0, behavior: smooth ? "smooth" : "auto" });
}
window.addEventListener("hashchange", () => routeView({ smooth: true }));
routeView();

await refresh();
addActivity("Trust plane connected", "Live state synchronized", "success");
setInterval(() => {
  if (byId("auto-refresh").checked) refresh();
}, 10_000);
