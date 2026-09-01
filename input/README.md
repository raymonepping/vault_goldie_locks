# Input register

This directory preserves design input and decision records. It is evidence of how the project
evolved, not the canonical operational contract. When an input conflicts with implementation,
[the specification](../docs/01_spec.md), source code, and `GET /api/status` take precedence.

| File | Role |
|---|---|
| [01.md](./01.md) | Original migration concept and research discussion |
| [02_phase1_oss_decisions.md](./02_phase1_oss_decisions.md) | OSS baseline decisions |
| [03_application_decisions.md](./03_application_decisions.md) | Connected-application decisions |
| [04.md](./04.md) | AirLock design discussion that introduced static KV history migration |
| [05.md](./05.md) | Follow-up security review and threat-model input |
| [06_schema_v4_decisions.md](./06_schema_v4_decisions.md) | Adopted schema-v4 decisions and explicit limitations |

Files 01, 04, and 05 remain close to their original wording for provenance. They can contain
proposals that were refined or rejected; do not use them as runbooks.
