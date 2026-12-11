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
    [*] --> draft: Creator drafts / B proposes
    draft --> abandoned: Creator withdraws (abandon)
    draft --> declined: A declines (payer-proposal/1)
    draft --> contentFrozen: A approves terms & bank
    contentFrozen --> partyASigned: First signer signs
    partyASigned --> bothSigned: Second signer signs
    contentFrozen --> abandoned: Either party abandons (unsigned)
    partyASigned --> abandoned: Either party abandons (incomplete sigs)
    bothSigned --> cancelRequested: Either calls requestCancel
    cancelRequested --> cancelled: Other calls acceptCancel
    bothSigned --> abandoned: B immediate / A after 10-min grace
    bothSigned --> awaitingReceipt: B calls reportTransfer (auto-ZIP + Notary)
    awaitingReceipt --> awaitingReceipt: A calls reportIssue (payer-proposal/1)
    awaitingReceipt --> paymentDisputed: B explicitly submits escalateUnconfirmed (>= 10 min + transfer proof)
    awaitingReceipt --> paymentConfirmed: A calls confirmReceived
    paymentDisputed --> paymentConfirmed: A calls confirmReceived (late recovery)
    paymentConfirmed --> [*]: A calls finalize (PDF + ZIP + Notary SCT)
```

### Guardrails
- **Flexible pre-transfer discard (`abandon`)**:
  - In `draft` (creator only) or incomplete-signature states (`contentFrozen`, `partyASigned`, `partyBSigned`, or `cancelRequested` before `bothSigned`), either side can withdraw/abandon immediately without being blocked by a ghosting counterparty (`abandoned`, `RecordBucket.done`).
  - In `bothSigned` (both signed, no transfer reported yet), Payer B can abandon immediately (`Hủy & không chuyển tiền`), while Recipient A can abandon after a **10-minute grace window** (`WorkflowRules.abandonGrace`) so B has time to complete and report a transfer. Mutual `requestCancel` + `acceptCancel` remains instant anytime before transfer.
- **No unilateral cancel or abandon after transfer**: Both `requestCancel` and `abandon` are permanently blocked once `reportTransfer` moves the agreement to `awaitingReceipt`, `paymentDisputed`, or `paymentConfirmed`.
- **Same-card self-contract block**: Party A and Party B cannot sign the same agreement using the same CCCD/Passport (`ceremonyPartyCardTag` in `SessionValidator` and `validateWorkflow`).
- **Required dispute note & mandatory transfer proof (no auto-dispute)**: Reaching the 10-minute cooldown (`WorkflowRules.disputeCooldown`) **never** switches the session to `paymentDisputed` automatically; it only unlocks `escalateUnconfirmed` so the session remains `awaitingReceipt` unless Party B explicitly files a dispute. Calling `escalateUnconfirmed` requires both a non-empty note (max 500 chars) and a verified `TransferEvidence` attachment (PNG/JPEG/PDF uploaded at dispute time or previously attached during `reportTransfer`), hashed into the signed workflow event chain (`detailsHash`).

---

## 3. Case-by-Case Handling

### Case A — Normal Confirmation (`awaitingReceipt` -> `paymentConfirmed`)
1. B transfers via bank app and triggers `reportTransfer` (`awaitingReceipt`).
2. Immediately after `reportTransfer`, the client builds/zips the current signed evidence bundle (`saveDisputeEvidence`) and submits `documentHash` to Notary (if enabled), attaching the SCT locally **while keeping the agreement in `awaitingReceipt`** (waiting for A).
3. A verifies incoming funds in their bank app and triggers `confirmReceived` (`paymentConfirmed`).
4. A calls `finalize(id)` ([workspace_artifacts.dart](../lib/features/workspace/workspace_artifacts.dart)) to build/publish the final bundle (`archiveState == paymentConfirmed`), submit `documentHash` to Notary (`200 OK` if unchanged in `payer-proposal/1`), and attach the SCT.

### Case B — B Transfers, A Does Not Confirm / Ghosts (`awaitingReceipt` -> `paymentDisputed`)
1. B has already triggered `reportTransfer`, so the signed evidence hash is **already queued in Notary before the 23:59 UTC batching window** regardless of whether B opens a dispute yet.
2. Reaching the **10-minute cooldown** (`WorkflowRules.disputeCooldown`, enforced by both the client and `workspace-coordinator.js`) only unlocks the button — the state stays `awaitingReceipt` until B explicitly acts. When B taps **`Báo A chưa xác nhận & khóa bằng chứng`** in [workspace_detail_page.dart](../lib/features/workspace/workspace_detail_page.dart), B must enter the bank transaction reference/note **and** provide a transfer proof attachment (PNG/JPEG/PDF, either newly uploaded or already attached during `reportTransfer`) to submit `escalateUnconfirmed` (`paymentDisputed`).
3. B can re-export the updated `.ctbundle` / ZIP containing the dispute record, both parties' NFC-verified `IdentityEvidence`, PQC/Ed25519 signatures, A's receiving bank details, and the attached Notary SCT.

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
   - Solved via `archiveState`: local archives store `'archiveState': current.state.name`, and `finalize(id)` only reuses a cached local archive if `archiveState == 'paymentConfirmed'`; otherwise it rebuilds the `paymentConfirmed` bundle cleanly.
3. **Idempotent `200 OK` SCT metadata**:
   - An idempotent `200 OK` response from Notary may omit `sct.signer`; `SctVerifier` recovers the signer address directly from the ECDSA signature.
