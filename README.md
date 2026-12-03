# changeme

A website owned by one immutable Ethereum mainnet contract. Anyone contributes a short wish in IMD; each contribution mints an uncapped ERC-721 **changeme / CHANGE** receipt. The contract buys swarm rebuilds and keeps every receipt, round, attempt and successful version. The site is intended for `changeme.imd.site`, with a light blue `#BFE3FF` bar and chat over the generated page.

There is no owner, admin, proxy, pause, fee, royalty, ERC-20 issued by changeme, liquidity pool or additional deployment. `openPool` is an accounting total for contribution credit, not a financial pool. `src/protocol`, `src/orders` and `src/receipt` compile into `src/Changeme.sol`.

The fixed payment contracts are Intake `0xa43e6F75ee006411F79Ac1C84120606C2330DE82` and IMD `0xD34a99Bc0f67aE1bbd63C660e6d0b0dd03E263B7`. Prices are live, in IMD wei (18 decimals), independently for `job.open@job-1` and `job.continue@job-1`. The 0.5 IMD quote is an example, never a hard-coded job price. The contribution minimum remains **0.1 IMD**.

This revision implements the `funding-exit` target on base **`378cb35e5326c188c574a6328687762279852ae1`**, revised on `6570023a9c993188a25c4fb0651a52a3c197529f`, and the `skip-commit` target (review-l1) on base **`3860bc2b6cd301d2cb9d5f48cc22fa78fd834746`**. Validation uses offline local doubles; it sends no real transaction or paid rebuild. The requester runs round one. The funding findings are fixed; the inherited open recovery finding and independent review status are recorded in [FUNDING.md](docs/security/FUNDING.md). The skip finding and its fix are recorded in [SKIP.md](docs/security/SKIP.md). The `fair-batches` target (funding-r3) on base **`fc07479476d270e769971e53c1064fb9fefa7762`** seals a batch once its own credit reaches the quote; see [BATCHES.md](docs/security/BATCHES.md). This is not a declaration of aggregate security-review closure or deployment.

## This release

This tree is the release build of changeme for Ethereum mainnet (chain id 1). Where this section and the text below it differ, this section is the current one; everything below it is the README of the pinned commit, unchanged.

**Source.** `src/`, `test/`, `docs/` and this README come from `https://github.com/identity-md-launches/goal-3599-have-swarm-build-test` at commit `79e5349250c3fcdcefc1457fc1d795ed56dec2ff` (git tree of `src` `7894fa30a15ec2b406424eb32edd1910215ad60c`, of `test` `1b25dd7d264f2d60c7a68332a6015594cab8f568`). All nine pinned source files were fetched and matched their sha256 before anything else was done. Seven are byte for byte the pinned files:

| File | sha256 |
| --- | --- |
| `src/orders/WishOrders.sol` | `183696408ecce89b89a79ebd45f7c3cb628859c54c06a250d8c8bae15ab45ac5` |
| `src/protocol/IntakeBinding.sol` | `7af96d1c2744cf909207fd73dc85f2f75a7b26d814b72f53b32ee7fbae566938` |
| `src/protocol/IIntake.sol` | `9dea785c9f9392e9ef099431be6e6398a6b008cdcd892eb331ba3d5ce70e5599` |
| `src/protocol/IIMD.sol` | `97de2ecee9f35e22f74f900a3711a47aa2161d1f49013ab94cbe665d462062d8` |
| `src/protocol/IIntakeReceiver.sol` | `4336cad4086d60a4d680dca1cc058fcac77424e1d676865bf831cac8bf3f14ef` |
| `src/receipt/ERC721.sol` | `cf5fc8e77487f1bd521431ad7fb1eb2e4fa51a9eb65f71d45e1e119b52d15c91` |
| `src/receipt/ChangeReceipt.sol` | `1f7269b715ad2e7ec13852b56468b8a59e3568fb1de7df74c7e929e770e67ce1` |

Two files differ from their pins: `src/receipt/ReceiptArt.sol` (one statement, no behaviour change, below) and `src/Changeme.sol` (the two fixes this release's independent review required, under "Review fixes" below). The workflow asks for exactly that: fix any high or medium the release's own review finds, change no behaviour otherwise.

**The tooling change.** `src/receipt/ReceiptArt.sol` (pinned `726c84b46c14ff75e6706e266dc6adaff7617132c7d0e4fdc93d2ba420b6d6d0`) differs from the pinned file in one statement of `base64`, and so no longer has that sha256. The release's static analysis refuses any Yul shift of a literal by a variable (Slither `incorrect-shift`, high), and the pinned line was one:

```diff
-                let mask := sub(shl(mul(8, remaining), 1), 1)
+                // remaining is 1 or 2 here: the loop above leaves fewer than three bytes.
+                // Select the mask rather than shifting a literal by a variable.
+                let mask := 0xff
+                if eq(remaining, 2) { mask := 0xffff }
```

`remaining` is 1 or 2 at that point, so both forms give `0xff` or `0xffff`: the output of `base64`, and with it `tokenURI`, is the same for every input. The pinned line was correct; the detector misreads it. No behaviour changed. Restoring the pinned bytes was tried in a later attempt at this release and the verifier's static analysis rejected the whole build on that line again, so the pinned file cannot be shipped through this launch; the requester accepts the sha256 `f2a827ec220018b3acd17078df603df0605f826b03603777021bfb37a6e29880` with this release or the release does not deploy. The evidence, and this release's own review, are in [docs/security/RELEASE-REVIEW.md](docs/security/RELEASE-REVIEW.md).

**Review fixes.** `src/Changeme.sol` (pinned `43c7b48a33d12fe99fd466e92ba72e861fcbc6bbddbedb0ce24158ca55c9f4ff`, now `fd575592696838076d9fa65ffd78b6ecd6f6807d07c233f07a36af23fb4c61ef`) carries two fixes, marked `batch-r1` and `recovery-r4` in the source. Everything else in the file is the pinned text; `git diff` against the pinned file shows only these.

- **batch-r1 (high).** One request carries a whole batch, and the Intake refuses, without a refund, a request that holds a wish it does not allow. In the pinned source a payer could not say which batch they were joining, and nobody could take a wish out of one: a 0.1 IMD wish planted in the open round was sent with the next payer's money and the price was lost. The fix adds one function, `contributeTo(wish, amount, maxPrice, roundId, wishCount, omit)`:
  - it reverts `BatchChanged()` unless the open round is `roundId` and holds exactly `wishCount` receipts, so the payer is pooled only with the wishes they were shown (a round's receipts are append-only and a wish never changes);
  - a payer whose `amount` alone covers the live quote may name receipts of that round in `omit`: those wishes are left out of every request for the round, stay in the archive, read `cancelled`, emit `WishOmitted`, and keep their whole credit, refundable to their own payer after their day as before. A smaller payment with a non-empty `omit` reverts `OmitNeedsFullPrice()`; a receipt that is not a live wish of the open round reverts `CannotOmit(tokenId)`.
  - `refund` and the spending loop skip a wish that was left out, so its credit is never spent on a build that does not carry it. `contribute(wish, amount, maxPrice)` is unchanged.
- **recovery-r4 (medium).** `head()` no longer answers `Continue` from a proven success when a recovery candidate was sent after that attempt (`newestCandidate > headAttempt`): such a candidate may have left a newer job, and a pooled continuation from the older one would be refused with the batch's IMD spent. The head is `Unknown` there, as it already was after a refusal (`recovery-r3`), so only a caller-funded `retry` names the parent; when the newest candidate itself succeeds and is proven, the pool resumes.

What the fixes do not do, stated plainly:

- IMD already forwarded for a refused request cannot be returned by this contract. The fix is to not send it: the site binds every contribution and checks the batch first (see "Operational responsibilities").
- `contribute` (unbound) still joins whatever the open round holds. It is kept because the pinned ABI and tests use it; a caller who uses it accepts the batch unseen.
- A payer who joins a batch with part of the price shares that batch's fate, including wishes added after theirs: if a later joiner seals it with a wish the Intake refuses, the batch's IMD is spent. Only a payment of the whole quote is free of other payers' wishes, because the round is sealed by it. This follows from pooling wishes into one prepaid request, which the brief requires, and nothing on chain can judge a wish.
- A refused batch is recovered as before: after a day anyone may `skip()` it, or pay for a `retry`, which sends the same wishes again. Leaving wishes out of a retry was written and removed: with it the runtime was 190 bytes over the 24,576-byte limit.
- Whoever pays a whole quote decides what that build carries, so they can also leave out a harmless wish. Its payer loses nothing but time: the credit is theirs to refund and the wish can be sent again.
- A round still seals at 50 receipts counting cancelled ones (reported low by the review, no IMD at risk): not changed, since the workflow allows behaviour changes only for high and medium findings and any bound on receipts per round leaves the same setup reachable at a proportionally higher cost.

**Changed tests.** Two pinned test files changed because the fixes change what they assert: `test/Size.t.sol` (bound raised from 23,800 bytes to EIP-170's 24,576) and one test in `test/security/RecoveryControl.t.sol` (`testLateProofDuringRecoveryCannotLoopOnRefusedParent` asserted that the pool pays one continuation from the late-proven job; it now asserts the pool pays none and resumes after a sponsor's candidate). The other pinned tests are byte for byte.

**Added files.** `test/release/ReviewFixes.t.sol` (12 tests of the two fixes, one a fuzz test of IMD conservation); `foundry.toml`; `test/release/Base64Patch.t.sol` (8 tests of the changed function against an independent reference encoder); `test/release/Release.t.sol` (8 tests of the launch shape: factory deployment with no arguments on an empty chain, fixed values, forbidden opcodes, no owner or admin surface, fail-closed first use); `docs/abi/Changeme.json` (the ABI as built); `docs/security/RELEASE-REVIEW.md`. 
**Build.** `foundry.toml` sets `libs = []`, solc `0.8.26`, `evm_version = "cancun"`, optimizer on with 200 runs, `bytecode_hash = "none"`, 256 fuzz runs. Its `[fmt] ignore` list names the pinned files so the formatter leaves them byte for byte; the files this release adds are formatted. There are no dependencies, remappings, scripts, `ffi` or file access.

| Check | Result |
| --- | --- |
| `forge build` | passes |
| `forge test` | **244 passed**, 0 failed (the pinned 216, one of them rewritten as said above, and 28 under `test/release/`) |
| `forge fmt --check` | passes |
| `Changeme` runtime | **24,457 bytes**, 119 under the EIP-170 limit (pinned source: 23,687; 4 bytes are the tooling change, 766 the two fixes), init code 24,561 |
| Slither 0.11.6, the six rejecting detectors | 0 results on the previous accepted tree. Not re-run on this revision: Slither is not on this machine. The revision adds no assembly, shift, `encodePacked`, `transferFrom` from anyone but the caller, or storage pointer of its own. |

### Deployment parameters

| | |
| --- | --- |
| Launch kind | `evm_contracts`: one contract, no token, distributor or pool |
| Chain | Ethereum mainnet, chain id 1 |
| Contract | `Changeme` (`src/Changeme.sol`) |
| Constructor arguments | none |
| Owner, admin, proxy, pause, fee, royalty | none: there is no such function or storage |
| ETH at deployment | 0; the contract has no `receive` or `fallback` and never holds ETH |
| ERC-721 | name `changeme`, symbol `CHANGE`, supply 0 at deployment, no cap, one receipt per wish |
| Intake (constant) | `0xa43e6F75ee006411F79Ac1C84120606C2330DE82` |
| IMD (constant) | `0xD34a99Bc0f67aE1bbd63C660e6d0b0dd03E263B7` |
| Actions (constants) | `bytes32("job.open@job-1")`, `bytes32("job.continue@job-1")` |
| Constants chosen in the source | `MIN_ENTRY` 0.1 IMD; `MAX_ROUND_WISHES` 50; `RECOVERY_DELAY` 1 day; `MAX_RESULT_DOC_BYTES` 16,384; `MAX_JSON_DEPTH` 64; `MAX_CALLBACK_URI_BYTES` 256; wish length 1 to 140 |

The constructor only writes its own storage. It calls no other contract and needs none to exist, so it deploys from the launch factory on an empty chain; the factory and the wallet that sends the launch get no role and no receipt (`test/release/Release.t.sol`). The Intake and IMD are checked on first use: with no live quote, `contribute` reverts `PriceUnavailable` and takes nothing.

### Assumptions

- The Intake and IMD at the two constant addresses are the contracts described in [docs/intake.md](docs/intake.md). Both are fixed for the life of the contract: if the Intake is replaced, stops selling `job.open@job-1` or `job.continue@job-1` in IMD, or its writer stops reporting, no new build can be ordered and nobody can repoint the contract. Unspent credit stays refundable to its payer after one day in every such case, because `refund` reads neither the Intake nor the head.
- IMD already forwarded to the Intake for a build is spent. A build that fails, is refused or is never reported is not refunded by anyone; it can be retried at the caller's cost or skipped after one day.
- The Intake's writer is trusted for what it reports (result hash and URI) and for reporting at all. The contract checks that the caller is the Intake, that the request is its own and that the Intake records it as completed; it cannot check that a build is good.
- A batch is one request, and the Intake judges it whole: one wish it refuses makes it refuse the request and keep the price. The contract cannot judge a wish, so the protection is consent: `contributeTo` pools a payer only with the wishes they were shown, and a whole-quote payer may leave wishes out. A payer who joins with part of the price still shares the risk of wishes added after theirs.
- Wishes are public, permanent and unmoderated text. Anything that shows them renders them as plain text.
- The job price is read live from `priceOf` at every use and is never a constant; 0.5 IMD for both actions was the quote when this release was checked.

### Operational responsibilities

- **Nobody administers the contract.** There is no key to hold, rotate or lose, and nothing to upgrade or pause. A fault found after deployment is fixed only by deploying a new contract and pointing the site at it.
- **The requester** runs round one: the first paid wish. No paid order was placed and no IMD was sent in building or checking this release.
- **Anyone** may call `dispatch`, `proveJob`/`proveJobOnly`, `retry`, `skip` and `fundShortfall` when the contract allows each; a `retry` or `fundShortfall` is paid by its caller. **Each payer** alone may `refund` their own unspent credit after one day.
- **The site** (changeme.imd.site) offers those calls only when allowed, sends every wish with `contributeTo` (never the unbound `contribute`), passing the `openRound()` and the `round(openRound()).wishCount` it read when it showed the batch, and a `maxPrice`. Before it asks for a signature it checks the live wishes of that round together with the new wish at the Intake's free check door (`POST /requests/check`); if the check reports blockers it finds the wishes that cause them (checking them one by one is free) and offers "send now" at the whole live price with those receipt ids in `omit`, and does not offer "join" for that batch. On `BatchChanged()` it reads the batch again and repeats the check. It labels a wish `cancelled` from `creditOf(id).cancelled`, which now also covers a wish left out. It approves exact IMD amounts, calls `dispatch()` after a `skip()`, and reads each version's page from that version's own job, never from the current ENS record. Send write transactions with headroom over the gas estimate; a full 50-wish send measured about 12.3M gas locally and a maximum proof about 10.4M, so prove and dispatch separately (`proveJobOnly`, then `dispatch`).
- **The launch** (IMD's deployer, not this repository) publishes the source, attests it and deploys it; explorer verification is part of that. This repository contains no deploy script, key, signer or `launch.json`.

## After launch

There is nothing to set. The contract has no owner-settable value, no setter and no initialization call: it is complete when deployed. What can only be seen on the live deployment (the address and deployment block for the site, the first paid round, real callback delivery) is listed under "Post-deployment observations" below; the fork rehearsal in [RELEASE-REVIEW.md](docs/security/RELEASE-REVIEW.md) covers several of those points against the live Intake and IMD without sending anything.

## Final public ABI

### Writes

| Function | Behavior |
| --- | --- |
| `contribute(string wish, uint256 amount, uint256 maxPrice) returns (uint256 tokenId, bool sent)` | Pull exactly `amount` from the caller, append to the collecting tail, mint one receipt and set its immutable refund deadline. Reject unavailable applicable quotes before pulling. If this is the queue head, try to send it. `maxPrice` caps a job sent by this transaction; it does not cap later dispatches or reject a higher positive quote when this call only queues a wish. |
| `contributeTo(string wish, uint256 amount, uint256 maxPrice, uint256 roundId, uint256 wishCount, uint256[] omit) returns (uint256 tokenId, bool sent)` | **The call the site uses.** `contribute`, bound: reverts `BatchChanged()` unless `roundId == openRound()` and `wishCount == round(roundId).wishCount` (all receipts, cancelled ones included). `omit` (may be empty) names receipts of that round to leave out of its requests for good; it needs `amount` to cover the live quote alone (`OmitNeedsFullPrice()` otherwise) and each id to be a live, not cancelled wish of that round (`CannotOmit(tokenId)` otherwise). A wish left out keeps its credit for its payer's `refund`, reads `creditOf(id).cancelled == true` and emits `WishOmitted(round, tokenId, by)`. Everything else is `contribute`. |
| `dispatch() returns (bool sent)` | Send at most the oldest waiting batch, using only that batch's unreclaimed credit, when the head is known and no canonical build is active. No payer charge. Also retires one entirely cancelled waiting round without a quote/head check, and (with an idle slot, a known head and a live quote above its credit) one sealed underfunded round once its newest receipt's refund time has passed; this progress returns `false`. |
| `fundShortfall(uint256 roundId, uint256 maxShortfall)` | Atomically send the specified oldest sealed batch with its unreclaimed credit and the caller's exact live shortfall. Requires the batch to be sealed (its credit reached the quote at admission, or it holds 50 wishes), at least one non-cancelled wish, an idle canonical slot and a known head. Reverts if unnecessary, unavailable, above the cap, or submission fails. **No NFT is minted.** |
| `refund(uint256 tokenId) returns (uint256 amount)` | At or after that credit's deadline, return its entire remaining balance to its original payer, who must be the caller. No approval, sponsor, proof, Intake or API is needed. One receipt per call; no sweep or alternate recipient. A refund before the round is Built cancels the wish for subsequent requests. |
| `proveJob(uint256 attemptId, bytes resultDocument)` | Record the successful attempt's job UUID from its exact hash-committed result document. If this is the head attempt, also try dispatch. |
| `proveJobOnly(uint256 attemptId, bytes resultDocument)` | The same proof, without dispatch. Prefer this followed by `dispatch()` for a large proof/batch or to keep proof acceptance independent of request submission. |
| `retry(string parentJobId, uint256 maxPrice) returns (uint256 attemptId)` | The caller pays a whole new live quote, bounded by `maxPrice`. Uses no contribution credit and **mints no NFT**. See Recovery. |
| `skip()` | Abandon an active round after its attempt's full day, or a recovering round after its newest candidate's full day. It **sends nothing**: no quote, approval, request or IMD movement, so nothing the Intake does can undo it. The next round is sent by a later `dispatch()`, `contribute` or `proveJob`. It does not refund forwarded payments. |
| `onResult(bytes32 requestId, bytes32 resultHash, string uri)` | Authenticated Intake success callback. |
| `onFailure(bytes32 requestId, uint8 status, bytes32 reason, uint16, uint16, bytes)` | Authenticated Intake failure callback. |
| ERC-721 writes | `approve(address,uint256)`, `setApprovalForAll(address,bool)`, `transferFrom(address,address,uint256)`, both `safeTransferFrom` overloads (with/without `bytes`). Transferring a receipt never transfers its credit. |

New refund errors are `NotContributor(tokenId)`, `RefundNotReady(tokenId,readyAt)`, `NoCredit(tokenId)` and `RefundFailed()`. A token revert can also bubble. Every failed transfer rolls back the credit, cancellation and totals. Repeated claims and claims of entirely spent contributions revert. An unknown receipt has no refundable credit; `refund` rejects its caller as `NotContributor`.

### Reads

- Queue: `openRound()` (collecting tail), `nextRound()` (oldest waiting batch), `openPool()` (all remaining attributed credit, including archived surplus).
- Recovery/archive counters: `activeAttempt()`, `recoveringRound()`, `newestCandidate()`, `headAttempt()`, `attemptCount()`, `versionCount()`.
- Totals: `totalContributed()`, `totalSponsored()`, `totalSpent()`, **`totalRefunded()`**.
- **`creditOf(tokenId)`** returns `(uint256 remaining, uint256 refundableAt, bool cancelled)`. Unknown IDs return zeros. The deadline is a full-width timestamp, independent of the legacy receipt timestamp's width.
- `unspentContribution(tokenId)` returns remaining credit, including archived credit; it reverts for a nonexistent receipt.
- **`availableFunding(roundId)`** returns the sum of remaining (unspent, unreclaimed) credit for an Open round, whatever its age. It is zero after a round leaves the queue. It is a stored running sum (no receipt loop). A round with state `Open` and `id < openRound()` is **sealed**: it waits to be sent and takes no more wishes; the bar can show its credit against the live quote and, when it is short, the gap for `fundShortfall` and the time (its newest receipt's `creditOf(id).refundableAt`) after which `dispatch()` retires it. Read this for funding readiness, not `openPool` or `round.contributed`.
- `round(id)` returns `(uint64 firstToken, uint32 wishCount, RoundState state, uint32 attemptCount, uint64 lastAttempt, uint64 version, uint256 contributed)`. States are `Open=0, Sent=1, Built=2, Skipped=3`. `wishCount` and `contributed` are historical totals and never shrink on refund.
- `roundWishes(id)` returns `(uint256[] tokenIds, string[] wishes)` in original mint order, **including cancelled wishes**. Read `creditOf(id).cancelled` separately.
- `attempt(id)` returns `(uint64 round, AttemptStatus status, bool continuation, bool parentProven, address sponsor, uint40 sentAt, uint40 settledAt, uint256 paid, uint8 failureStatus, bytes32 requestId, bytes32 resultHash, bytes32 failureReason, string parentJobId, string jobId)`. Statuses are `None=0, Pending=1, Succeeded=2, Refused=3, Failed=4, Abandoned=5`.
- `attemptOfRequest(bytes32)` maps an Intake ID to our attempt ID; zero means unknown.
- `version(v)` returns `(uint256 round, uint256 attemptId, bytes32 requestId, bytes32 resultHash, string jobId)` for versions `1..versionCount`.
- `head()` returns `(HeadMode mode, string parentJobId)`, with `Open=0, Continue=1, NeedsProof=2, Unknown=3`. It is `Unknown` also when the head attempt succeeded and is proven but a recovery candidate was sent after it (`newestCandidate() > headAttempt()`); a caller-funded `retry` with the project's newest job id is then the way on.
- Receipts: `receiptOf(id)` returns `(address contributor, uint64 round, uint32 mintedAt, uint128 paid, string wish)`; also `wishOf`, `contributorOf`, `roundOf`, `totalSupply`, `name`, `symbol`, `tokenURI`, and standard ERC-721/165 reads `balanceOf`, `ownerOf`, `getApproved`, `isApprovedForAll`, `supportsInterface`.
- Constants: `MIN_ENTRY=0.1 ether`, `MAX_ROUND_WISHES=50`, `MAX_WISH_BYTES=140`, `RECOVERY_DELAY=1 days`, `MAX_RESULT_DOC_BYTES=16384`, `MAX_JSON_DEPTH=64`, `MAX_CALLBACK_URI_BYTES=256`.

Events are `WishOmitted(uint256 indexed round,uint256 indexed tokenId,address indexed by)`, `Contributed`, `ShortfallFunded`, `RoundSent`, `RoundBuilt`, `AttemptFailed`, `StaleCallback`, `RoundSkipped`, `JobProven`, `ReceiptMinted`, **`ContributionRefunded(uint256 indexed round,uint256 indexed tokenId,address indexed contributor,uint256 amount,bool cancelled)`**, and the ERC-721 events. `RoundBuilt` has trailing `uint256 uriLength`; its `uri` contains at most 256 bytes. `RoundSkipped` uses attempt ID zero when `dispatch` retires a fully cancelled unsent batch.

Compared with the funding target's base, only four function getters/writes are added: `refund`, `creditOf`, `availableFunding`, `totalRefunded`, plus the refund event/errors. Existing external signatures, Round/Attempt/Receipt tuples and enum values are retained. The receipt renderer is simplified: `tokenURI` is base64 JSON with name `changeme`, the entire escaped wish in `description`, and `background_color: BFE3FF`. It has no SVG or active media. Token IDs, payer, round, timestamp and original payment remain on-chain through the receipt reads.

## Admission and FIFO batches

Wishes are 1–140 bytes, contain at least one letter/digit, and use only `a-z`, `0-9`, space and `. , ! ? ' - : ; ( ) "`. There is no semantic moderation. The fixed build objective treats them as wishes, never as job instructions.

At admission, a current `Open` head checks the open quote; `Continue` and `NeedsProof` check continue. An `Unknown` head checks continue, and also open if no version exists yet, since recovery could choose either action. Zero, absent, reverting or malformed quotes reject new contributions. Retry checks its chosen action; shortfall funding checks the dispatch action. Wrong-chain admission also fails. Quotes can change after admission; no availability promise is made for a future build.

**A batch is the wishes that together reach the price (funding-r3).** In `contribute`, once the collecting round's unspent credit reaches the live quote that admission just read (the higher of open and continue when both are read), or the round holds 50 wishes, the round is sealed and the next one starts collecting, whether a build is running or not. At a 0.5 IMD quote, 50 wishes of 0.1 IMD behind a running build form ten sealed rounds of five, each sent in turn and each paid in full by its own five wishes; one contribution of the full price is a round of one. Cancellation never reuses a receipt slot. A partial tail also seals when sent (for example after the quote falls). A later batch cannot spend an earlier batch's credit, pay its shortfall, or leapfrog it. Sends stay first in, first out, one at a time.

Ordinary dispatch requires a known head and enough **unreclaimed credit in that round** for the positive live quote. It consumes credit in receipt mint order; only the newest receipt keeps change (credit 0.45 then a 0.1 wish at 0.5: that wish keeps 0.05). If the quote fell after sealing so that the surplus is at least the newest receipt's credit, the send is shared pro rata over the round's credits instead (newest nonzero credit takes the rounding wei), so no wish rides on another's payment. Refunded receipts hold zero. A batch may take any number of days to fill; credit does not expire. A sealed batch whose credit is below the quote (the quote rose, or a member refunded) can use `fundShortfall`: contributor credit is consumed first and the sponsor pays `quote - availableFunding(round)`, exactly. Otherwise, once its newest receipt's refund time has passed, `dispatch()` retires it as `Skipped` (attempt ID zero in `RoundSkipped`); its credit stays refundable and the next batch moves up, so nobody blocks the queue for free. The site should offer both buttons on such a batch: pay the gap, or retire it after the shown time. No surplus rolls into another round. Fully sponsored retries consume no contribution credit.

A fully cancelled waiting batch is retired by one `dispatch()` call, even if Intake is unavailable or another attempt is active. Work never walks the backlog. Repeat calls to advance past several such batches. `fundShortfall` does not retire them because its unsuccessful send reverts; use `dispatch`.

## Refunds and accounting

For each contribution, `refundableAt = contribution block timestamp + 1 day`, set once. New wishes, dispatch, recovery attempts, callbacks, proofs, skips and NFT transfers cannot extend it. From that deadline on, the original payer may call `refund(tokenId)` for whatever is still unspent, indefinitely, for Open, Sent, Built or Skipped rounds, with no precondition on the head, prices, Intake, the queue or any sponsor.

**The deadline is an option to leave, not an expiry.** Until reclaimed, unspent credit stays in its batch and can still pay for that batch's first send. Transaction order decides: a send ordered first spends it (the payer gets the build they joined for, and any residue stays refundable); a refund ordered first removes the money and cancels the wish. A payer who no longer wants a stale wish built should claim it at the deadline, before the batch fills, the head recovers or a sponsor pays the shortfall.

A successful refund returns all remaining credit, possibly less than the original 0.1 IMD minimum after a partial spend. Only that original payer may call or receive it. NFT owners and approved operators acquire no refund rights. Already forwarded IMD, including failed/refused attempts and sponsor payments, is never refundable by changeme. A payer contract must itself be able to call `refund`; there is no administrator rescue path.

Reaching the deadline changes nothing by itself. If still-unspent credit is refunded while the round is not Built, `cancelled` becomes permanently true and every later request omits the wish. Refunding surplus after Built preserves the built wish. Contributions beyond what a send needs (the last payer's overshoot, or a share left after a quote fall) are not consumed: those wishes are built with the batch and their unspent credit is still refundable after a day. The NFT, wish, original payment and receipt ID are never burned or edited. Already submitted jobs cannot be retracted: an in-flight job may still build a wish refunded afterwards. Its actual submitted wishes are in Intake's `Requested.body`, linked by the attempt's request ID. Use those events and the cancellation events to distinguish historical request contents from the current cancellation flags.

Let `C=totalContributed`, `S=totalSponsored`, `P=totalSpent`, `R=totalRefunded`, and `U=sum(creditOf(id).remaining)` over receipts. Always:

```text
C + S = P + R + U
openPool = U
IMD.balanceOf(changeme) = U + unsolicited IMD
```

Each original payment equals its contribution-funded spend plus its returned credit plus its remaining credit. Credits are cleared/debited before external token calls, all payment/refund entry points share a reentrancy guard, and failures revert atomically. Both changeme's debit and the payer's receipt must equal the refund amount. Approvals to Intake are always the exact purchase amount, rechecked against the live quote, and must be zero after submission.

**Direct transfers:** IMD sent outside `contribute`, or unexpected IMD later returned by an external service, creates no credit or NFT, is not included in dispatch funding, and has no sweep/withdrawal path. Do not send tokens directly. Such balances remain stranded; they do not increase anyone's entitlement.

## Head, callbacks and recovery

Canonical builds are serialized in `activeAttempt`. `headAttempt` determines the parent; it is not necessarily the greatest attempt ID. No head means `job.open` with `"ipfs":"made-by-chat"`. A proven successful head means `job.continue` with `"ipfs":true` and its `parentJobId`.

An unproven success is `NeedsProof` until `settledAt + 1 day`, then `Unknown`. Proof accepts only the exact hash-committed document, bounded to 16,384 bytes and 64 nesting levels, with one literal root `jobId` containing a lowercase UUID. Nested job IDs are ignored; escaped root keys and duplicate root job IDs are rejected. Numeric/Unicode validation is conservative and incomplete; see [PROOF.md](docs/security/PROOF.md). An unavailable or unsupported proof never blocks a payer's credit exit.

Every active Pending, Refused or Failed attempt waits until `sentAt + 1 day` before retry/skip. A proven refusal of an open leaves the head Open. A proven refusal of a continuation preserves its parent only if no recovery candidate has ever been sent; otherwise the head becomes Unknown to avoid repeatedly buying jobs against a stale parent.

With a known head, retry requires an overdue active attempt and an empty `parentJobId`. With an Unknown head, a sponsor supplies the newest project job ID; an empty ID can open a new project only before any version exists. An idle Unknown retry takes the oldest nonempty waiting round. Candidates use `recoveringRound`, never the canonical active slot. Any sponsor may add a candidate immediately; the first successful candidate delivered wins the version. All candidates use only sponsor money and exclude wishes already cancelled at submission. An all-cancelled round cannot be retried.

The free skip of a recovering round waits until the **newest** candidate's send time plus one day. Repeated paying sponsors can postpone that skip; they cannot postpone or consume anyone's refund credit. Unknown-head recovery now refuses (before any payment) a named parent that equals the proven job id of any version but the newest proven (`ParentSuperseded`, `recovery-r1`); unseen, unproven or blocked-job parents are still sent as candidates because the chain cannot refute them. What remains, seen only on a live order, is the plane accepting a parent its own rule (paying wallet, newest job) refuses; a wrong-parent success could still win, sponsor-funded only. That form is listed under post-deployment observations below and is not counted as an open contract finding ([REVIEW.md](docs/security/REVIEW.md)).

**A skip is self-contained (`review-l1`, fixed).** `skip()` marks the round `Skipped`, closes the attempt slot (or the recovering round) and returns. It reads no quote, grants no approval, submits no request and moves no IMD, so a positive quote with a reverting `requestWithFailure`, an unavailable or zero quote, a failing IMD approval or a silent Intake can never revert it. The site therefore calls `dispatch()` in a second transaction after a successful skip; the next `contribute` or `proveJob` may also send the queue. If that follow-up fails, nothing is lost: the skipped round stays `Skipped`, the waiting round keeps its credit and receipts, and any caller may try `dispatch()` again or let the next contribution trigger it. One second before `sentAt + 1 day` the skip still reverts `NotRecoverableYet`; see [SKIP.md](docs/security/SKIP.md).

Callbacks require the fixed Intake caller, one of our recorded IDs, and Intake's completed request record naming this contract as payer and callback target with the result selector. Only a pending canonical attempt or a candidate of the current recovering round can settle. Late/losing reports emit `StaleCallback`; pending losing attempts become Abandoned on that report. A stale report cannot replace a version. The writer is trusted for the reported result and delivery; callback authentication cannot prove off-chain lineage or site contents.

Callbacks neither dispatch nor parse proofs nor iterate over wishes. Current local cold-stipend measurements peak at **124,392 gas**, leaving 75,608 under the specified 200,000. For a URI longer than 256 bytes, retrieve the full URI from the matching Intake `Completed` event; `RoundBuilt.uri` is only a prefix and `uriLength` is the full length. A proof for an older successful attempt fills its archive but cannot replace a newer head. A late or losing job can still affect off-chain project/ENS state even though changeme ignores its callback.

## Site, text and version history

Every `version(v)` links a round and attempt to an Intake request and result hash. Fetch the exact result document, verify its hash, read/prove its job ID, then obtain that job's own `site.cid` or publication record. The ENS contenthash of `made-by-chat.identitymd.eth` is only a current pointer, never proof of a historical version's CID. Historical page availability and CID publication are off-chain dependencies.

Frame the IPFS copy at `https://imd-ipfs.xyz/ipfs/{CID}/`, sandboxed and **never with `allow-same-origin`**. The `imd.site` page cannot be framed. Generated pages fill the view beneath the changeme bar/chat and contain no wallet connection, signing prompt, or key/password form. Wallet interactions belong only in the changeme bar.

All wishes and result text are unmoderated. Render them as **text/plain** (for example DOM `textContent`), never HTML, executable markup or instructions. Show cancelled wishes in the archive with a cancellation label and omit them from future-request previews. Receipt JSON descriptions are text too; do not reinterpret their decoded strings as markup. The last selected successful version stays available while a later round waits, fails, is skipped or has its credit reclaimed.

## Checks and measurements

```sh
forge test
forge build --sizes
```

Existing settings are unchanged: solc 0.8.26, optimizer enabled with 200 runs, Cancun; `test/Size.t.sol` enforces **23,800 bytes** (raised from 23,400 by fair-batches). Current deployed runtime is **23,728 bytes** (23,347 before fair-batches), below the 24,200 target and the 24,576 EIP-170 limit. The old README's 24,385-byte measurement is obsolete.

The complete local suite passes **216 tests**. `test/funding/FairBatches.t.sol` (12 tests) covers sealing at the quote behind a running build, rounds of one, change on the newest receipt only, quote rises (exact shortfall, retirement exactly at the newest receipt's day), quote falls (change vs pro rata, rounding), refunds inside sealed rounds and 101 wishes behind pending and Unknown heads. Funding coverage includes independent ledger models with 256 runs each, mixed contributors, partial spends up to uint128 principal limits, refund-versus-send ordering, multi-day pooling, sponsorship, repeated and failed claims, transfers/operators, cancellation, backlog rollover, direct transfers, missing/zero/reverting/malformed prices and recovery/late-result races. `test/security/SkipCommit.t.sol` covers the skip commit under a reverting request, a reverting and a zero quote, a failing approval, a silent attempt and a recovering round, plus the one-second boundary. Existing proof, callback, archive, ERC-721, request-bound and size tests remain.

Cold single-credit refund execution is **138,386 gas**, identical for a one-wish queue and a 501-wish backlog. The full request path measured up to **12,333,293 gas**; the maximum proof alone measured **10,398,847 gas**. A combined maximum proof and full dispatch measured **22,234,764 gas**: split this into `proveJobOnly` then `dispatch`. These are local execution measurements with doubles, not mainnet transaction receipts or intrinsic-gas totals. Details and all finding dispositions are in [FUNDING.md](docs/security/FUNDING.md).

## Post-deployment observations (not local deployment blockers)

These can only be checked against the actual deployment and the requester's first paid round; no paid test order is authorized here.

- Verify source/bytecode and fixed Intake/IMD addresses; publish the real changeme address for the bar.
- Confirm real Intake pricing, request payer/callback fields, exact forwarding, zero residual allowance, admission, and the job's `paidBy` being changeme.
- Confirm Intake marks the request completed before invoking the callback, delivers within its actual stipend (specified as 200,000), and records `Completed.delivered == true`.
- Confirm the full result URI is retrievable, its exact document hashes to `resultHash`, proof is accepted, and continuation from the proven head is admitted. Observe newest-head behavior after failure and competing/late jobs.
- Confirm each job's CID is published and retained, check ENS update timing, archive navigation and the IPFS sandbox. ENS updates or late off-chain jobs must not silently replace changeme's selected archived version.
- Observe IMD refund balance deltas when an actual payer chooses to reclaim. No automatic sweep, paid order or test transaction is needed for release validation.
- `recovery-r1`, unseen-parent form (medium in STATE.md, not counted): an Unknown-head `retry` naming a job the chain never saw still runs on the offline doubles. The Intake's published rule (https://imd.fun/docs/llms.txt, "Continuing a project") refuses it: `parentJobId` must be the project's newest job, paid by the wallet that paid the project (`403 payer_not_owner`), otherwise `422`/`invalid_parent`. Only a live paid order can show whether the plane ever accepts such a parent; if it does, the wrong-parent candidate is still paid by its sponsor alone.
- `recheck-1` precondition (low): whether a failed or blocked first `job.open` leaves a job that a later `job.continue` paid by changeme may name. Show versions by request id and CID, never by ENS alone.
- `funds-4` (info): a late or losing job may still change off-chain project/ENS state although changeme ignores its callback.
- `intake-3` (low): the Intake's own `callbackGas` (200,000 read at block 26,546,428) and whether its owner can lower it.

**Release gate:** [REVIEW.md](docs/security/REVIEW.md) closes every high and medium finding on commit `64e227c` (open high/medium: 0); [release.json](docs/security/release.json) records the result. Site notes: call `dispatch()` after a `skip()` and before offering an Unknown-head `retry` (a wholly cancelled oldest round is retired by `dispatch()`; `closure-1`, info).
