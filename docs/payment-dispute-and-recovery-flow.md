# Payment, Unconfirmed Transfer Dispute & Recovery Flow

This document describes the post-signing payment, unconfirmed-transfer escalation (`paymentDisputed`), late-confirmation recovery (`paymentConfirmed`), timing/concurrency handling, and Merkle/Notary anchoring behavior in `CivilTrust/app`.

---

## 1. Roles & Direction

- **Party A (`partyA`)**: Recipient of funds (*Bên nhận tiền*, e.g. borrower in a loan or seller receiving deposit). Supplies receiving bank account (`bankBin`, `accountNumber`, `accountName`) and confirms receipt (`confirmReceived`).
- **Party B (`partyB`)**: Payer (*Bên chuyển tiền*, e.g. lender or depositor). Transfers funds via VietQR/bank app and reports transfer (`reportTransfer`).
- Money flow is always **`B -> A`**.

Two workflow profiles are supported ([workflow_rules.dart](../lib/features/workspace/workflow_rules.dart)):
- `creator-independent/1`: Creator (A or B) prepares terms and signs first; the other party joins, verifies, and signs (`bothSigned`).
- `payer-proposal/1`: Party B proposes commercial terms; Party A supplies identity + receiving bank details and freezes the draft (`approve`), then A signs first and B signs second (`bothSigned`).

---

## 2. State Machine & Transitions

```mermaid
stateDiagram-v2
    [*] --> bothSigned: Both parties signed (NFC + PQC/Ed25519)
    bothSigned --> paymentPending: B calls reportTransfer
    paymentPending --> paymentPending: A calls reportIssue (payer-proposal/1)
    paymentPending --> paymentDisputed: B calls escalateUnconfirmed (with ref/note)
    paymentPending --> paymentConfirmed: A calls confirmReceived
    paymentDisputed --> paymentConfirmed: A calls confirmReceived (late recovery)
    paymentConfirmed --> [*]: A calls finalize (PDF + ZIP + Notary SCT)
```

### Guardrails
- **No unilateral cancel after transfer**: `WorkflowAction.requestCancel` is only valid up to `bothSigned`. Once `paymentPending` or `paymentDisputed` is reached, neither party can cancel the agreement.
- **Same-card self-contract block**: Party A and Party B cannot sign the same agreement using the same CCCD/Passport (`ceremonyPartyCardTag` in `SessionValidator` and `validateWorkflow`).
- **Required dispute note**: `escalateUnconfirmed` requires a non-empty note (max 500 chars, e.g., bank transaction reference / reason), hashed into the signed workflow event chain (`detailsHash`).

---

## 3. Case-by-Case Handling

### Case A — Normal Confirmation (`paymentPending` -> `paymentConfirmed`)
1. B transfers via bank app and triggers `reportTransfer` (`paymentPending`).
2. A verifies incoming funds in their bank app and triggers `confirmReceived` (`paymentConfirmed`).
3. A calls `finalize(id)` ([workspace_artifacts.dart](../lib/features/workspace/workspace_artifacts.dart)) to build/publish the final bundle, submit `documentHash` to Notary, and attach the SCT.

### Case B — B Transfers, A Does Not Confirm / Ghosts (`paymentPending` -> `paymentDisputed`)
1. B is in `paymentPending` and A does not respond.
2. B taps **`Báo A chưa xác nhận & khóa bằng chứng`** in [workspace_detail_page.dart](../lib/features/workspace/workspace_detail_page.dart), enters the bank transaction reference/note, and submits `escalateUnconfirmed` (`paymentDisputed`).
3. B taps **`Lưu / khôi phục gói hồ sơ ở trạng thái hiện tại`**, which runs `saveDisputeEvidence(id)`:
   - Validates both signatures (`requirePartyB: true`).
   - Builds the signed PDF + `.ctbundle` / ZIP (containing both parties' NFC-verified `IdentityEvidence`, PQC/Ed25519 signatures, A's receiving bank details, and B's transfer/dispute events).
   - Submits `documentHash` (`keccak256(agreement.pdf)`) to the Notary service (if enabled) so it enters the daily Merkle tree and attaches the returned SCT locally.

### Case C — Late Recovery: A Confirms After `paymentDisputed` (`paymentDisputed` -> `paymentConfirmed`)
1. `WorkflowRules.next` permits `WorkflowAction.confirmReceived` from `paymentDisputed` for `PartyRole.partyA`.
2. A confirms receipt -> session moves to `paymentConfirmed` (timeline advances from step 5 to step 6/7).
3. On B's device, `WorkspaceWatcher` or manual refresh (`sync(id)`) pulls the updated `paymentConfirmed` session.
4. A calls `finalize(id)` to publish the confirmed artifact to the coordinator so B can fetch the completed bundle.

---

## 4. Timing, Concurrency & Notary Anchoring

| Concern | Current Behavior |
| --- | --- |
| **Background polling** | `WorkspaceWatcher` polls the coordinator roughly every **45 seconds** while the vault is unlocked and the app is foregrounded, surfacing unread transitions via the bell icon and toast. |
| **Crash / ambiguous network recovery** | Before sending any `act(...)` mutation, `WorkspaceService` persists `pending: {action, session}` in the local encrypted vault. On network error, the client requires `sync(id)` rather than silently re-signing. |
| **Concurrent `escalateUnconfirmed` vs `confirmReceived`** | Coordinator optimistic version checks accept the first write and reject the second; the losing device runs `sync(id)` to converge. If `escalateUnconfirmed` lands first, A can still run `confirmReceived` from `paymentDisputed`. |
| **Notary / Merkle batching** | `POST /api/v1/agreements/submit` returns `201 Created` on first submission and `200 OK` (idempotent) if the same `documentHash` was already submitted. Daily Merkle proofs are queried later via `status` / `proof`. |

### Known Edge Cases
1. **PDF Hash Invariance (`payer-proposal/1` vs `creator-independent/1`)**:
   - In `payer-proposal/1`, `agreement.pdf` is frozen at `bothSigned` (`signedArchive`), so B's `saveDisputeEvidence` and A's later `_finalizePayer` submit the **exact same `documentHash`** (one Merkle leaf, idempotent `200 OK` on second submit).
   - In `creator-independent/1`, `artifacts.build(current)` renders `agreement.pdf` from the current session state. If B submits `saveDisputeEvidence` (`paymentDisputed`) and A later confirms and calls `finalize` (`paymentConfirmed`), Notary records **two** valid Merkle leaves (one for the disputed snapshot, one for the confirmed snapshot).
2. **Pre-confirmation local `archive` on Device A**:
   - In `creator-independent/1`, `finalize(id)` checks `record['archive'] == null` before calling `artifacts.build(current)`. If A saved a pre-confirmation archive locally before confirming receipt, `finalize(id)` will reuse that cached `local(id)` archive rather than rebuilding with `paymentConfirmed`.
3. **Idempotent `200 OK` SCT metadata**:
   - An idempotent `200 OK` response from Notary may omit `sct.signer`; `SctVerifier` recovers the signer address directly from the ECDSA signature.
