# changeme release build: source check, the one change, and an independent review

Date: 2026-12-03. Reviewer: the builder of this release, working from the pinned source and the live Ethereum contracts. This is a second, separate reading from [REVIEW.md](REVIEW.md); it did not rely on that review's conclusions. It is not a formal audit, and passing tests are not one either.

**Result: 0 high, 0 medium open.** One high-severity static-analysis report was fixed by a change that alters no behaviour (R-1). No other source line changed.

## 1. What was built

| | |
| --- | --- |
| Upstream | `identity-md-launches/goal-3599-have-swarm-build-test` at `79e5349250c3fcdcefc1457fc1d795ed56dec2ff` |
| Tree of `src` / `test` at that commit | `7894fa30a15ec2b406424eb32edd1910215ad60c` / `1b25dd7d264f2d60c7a68332a6015594cab8f568`, both confirmed with `git rev-parse` on the checkout |
| Pinned files | all nine fetched; each sha256 equals the brief's |
| Kept byte for byte | eight of the nine source files, every upstream test, every upstream document |
| Changed | one statement in `src/receipt/ReceiptArt.sol` (section 2) |
| Compiler | solc 0.8.26, Cancun, optimizer 200 runs, `bytecode_hash = "none"`, no libraries |
| `Changeme` runtime | 24,457 bytes after the two review fixes of section 8 (23,691 before them; 23,687 from the pinned source with the same settings) |
| Tests | 244 pass: the pinned 216 (one rewritten, section 8), 28 added under `test/release/` |

`docs/security/release.json` is the upstream gate's own record (its commit and its 23,728-byte measurement) and is kept as it was; the figures of this build are the ones in this table.

## 2. The one change (R-1)

The release's static analysis rejects a build outright on Slither's `incorrect-shift` detector. It reported, on the pinned source:

```
ReceiptArt.base64(bytes) (src/receipt/ReceiptArt.sol#163-197) contains an incorrect shift operation:
mask_base64_asm_0 = 1 << 8 * remaining_base64_asm_0 - 1 (src/receipt/ReceiptArt.sol#190)
```

The detector flags any Yul `shl`/`shr` whose shifted value is a literal and whose amount is a variable, on the theory that the operands were swapped. They were not: `sub(shl(mul(8, remaining), 1), 1)` is `(1 << 8·remaining) − 1`, the mask of the last `remaining` bytes, which is what the code needs. The report is a false positive in substance, but the check cannot be waived, so the line was rewritten:

```yul
let mask := 0xff
if eq(remaining, 2) { mask := 0xffff }
```

**Why this is the same function.** The loop before it runs while `input + 2 < end` and advances by three, so on exit `end − input` is 0, 1 or 2; the block is entered only when it is not 0. For `remaining = 1` the old expression is `(1 << 8) − 1 = 0xff`, for `remaining = 2` it is `(1 << 16) − 1 = 0xffff`. No other value reaches the line.

**Checked, not only argued.**

- Against the pinned encoder itself (a copy of the pinned file compiled beside the patched one in the builder's scratch area, which is not part of the delivery): `base64` on 5,000 fuzzed byte strings, `tokenURI` on 5,000 fuzzed strings, and every length from 0 to 400 with two fill patterns gave identical output.
- In the delivered suite, `test/release/Base64Patch.t.sol` compares the patched function with an encoder written separately in plain Solidity from RFC 4648: fixed vectors for one- and two-byte tails with all bits set and clear, inputs whose bytes before the tail are all ones (a wrong mask leaks them), every length to 200, fuzzed inputs, memory after the input filled with ones, canonical length/padding/alphabet, and the receipt `tokenURI` for each of the three tail classes.
- The pinned `test/ChangeReceipt.t.sol` vectors and round-trip tests pass unchanged.

The other shifts in the source that take a literal (`src/Changeme.sol` lines 791 to 886, bitmap membership tests inside Yul functions) are not reported by the detector, before or after the change, and were left alone.

## 3. Static analysis

Slither 0.11.6 was run on the final tree (it compiles `src/` with the repository's `foundry.toml`).

| Detector | Before | After |
| --- | --- | --- |
| `incorrect-shift` | 1 (R-1) | 0 |
| `suicidal`, `arbitrary-send-erc20`, `unprotected-upgrade`, `uninitialized-storage`, `encode-packed-collision` | 0 | 0 |

The remaining medium-impact reports are the same before and after, and each was read against the code:

| Report | Reading |
| --- | --- |
| `reentrancy-no-eth` in `contribute`, `retry`, `_dispatch`, `_send` | Every entry point that pays or moves credit takes the one `_lock`. The only external calls are to the two constant addresses, the Intake and IMD, neither of which calls back during `transferFrom`, `transfer`, `approve`, `priceOf` or `requestWithFailure`. The request id mapping is written after the request because the id is the request's return value; a callback for it before then is refused as `UnknownRequest`. Not a finding. |
| `uninitialized-local` (`j`, `sponsor`, `meaningful`) | Zero defaults are the intended start values. Not a finding. |
| `write-after-write` in the proof parser | The two writes to `state` are on different branches of a `switch`/early `continue`. Not a finding. |
| `divide-before-multiply` in `base64` | `4 * ((n + 2) / 3)` is the padded output length; rounding up first is the point. Not a finding. |

Low and informational reports (`timestamp` comparisons for the one-day rule, benign reentrancy and event ordering under the same lock) were read and are by design.

## 4. Independent review

Read in full: `Changeme.sol`, `IntakeBinding.sol`, `WishOrders.sol`, `ReceiptArt.sol`, `ERC721.sol`, and the mint path of `ChangeReceipt.sol`. Questions asked, and what the code answers:

| Id | Severity | Question | Finding |
| --- | --- | --- | --- |
| R-1 | high (tooling), fixed | Static analysis rejects the build | Section 2. Behaviour unchanged. |
| R-2 | none | Whose IMD can the contract move? | `_pull` is only ever called with `msg.sender`. `refund` pays `msg.sender` and only when it is the receipt's original contributor, with both balances checked after the transfer. Approvals to the Intake are for the exact live price and must read zero afterwards. No path sends IMD anywhere else. |
| R-3 | none | Who can settle a build? | A callback must come from the Intake, name a request id this contract recorded, and the Intake's own record must say that request is this contract's (payer, target, result selector) and completed. Only a pending canonical attempt, or a candidate of the round under recovery, settles; anything else is recorded as stale. |
| R-4 | none | Can the queue or the money get stuck? | `refund` reads neither the Intake nor the head, so unspent credit leaves after one day whatever else is happening. `skip` commits without reading a price or touching IMD. A fully cancelled or underfunded sealed batch is retired by `dispatch` without walking a backlog. |
| R-5 | none | Can a transaction "succeed" having skipped its work because it ran short of gas? | The one swallowed failure is the price read in `_dispatch` (`_livePrice` treats a failed `priceOf` as "not available" and returns without sending). For that call to fail from lack of gas while the 1/64 kept back still pays for the lock reset (an `SSTORE`, which needs more than 2,300 gas left) the caller would have to hold about 150,000 gas at the call, which forwards about 148,000 to a read that used 27,777 on the fork. So a gas estimate cannot land on a limit where the send is silently skipped; a send that starts and runs short reverts whole. `contribute` and `retry` read the price with `_requirePrice`, which reverts. `safeTransferFrom` reverts when the receiver hook fails for any reason. |
| R-6 | none | Can a wish break the order or the metadata? | Wishes are 1 to 140 bytes of `a-z`, `0-9`, space and `. , ! ? ' - : ; ( ) "`, with at least one letter or digit; `"` is the only byte needing an escape and is escaped in both the order body and the receipt JSON. No backslash, bracket, line break or control byte is accepted, so a wish cannot close the `[WISHES]` block or the JSON string. |
| R-7 | none | Does anything depend on who deploys? | No. The constructor reads neither `msg.sender` nor `tx.origin`, calls nothing, and takes no arguments. The runtime has no `DELEGATECALL`, `CALLCODE` or `SELFDESTRUCT` (`test/release/Release.t.sol` runs the launch floor's scan). |
| R-8 | low, accepted (inherited) | What is trusted and cannot be checked on chain? | The Intake's writer, for the result it reports and for reporting at all; the two constant contracts staying as they are; off-chain publication of each job's site. These are the trust assumptions listed in the README; none can be removed without an owner, which the brief rules out. The open items the upstream review left for after deployment (`recovery-r1` unseen-parent form, `recheck-1`, `funds-4`, `intake-3`) stand as written there. |

Nothing found here needs a behaviour change.

## 5. Rehearsal against the live Intake and IMD

The upstream tests use local doubles. To check the binding against the real contracts without sending anything, the patched `Changeme` was deployed inside a local fork of Ethereum mainnet at block 26,547,047 (read-only calls to an Ethereum mainnet RPC, repeatable against `https://ethereum-rpc.publicnode.com`; the fork test lived in the builder's scratch area, which is not delivered, because the suite must pass with no network). Nothing was signed or broadcast, no order was placed, and no IMD moved on chain.

Read from the chain: `priceOf` is `500000000000000000` (0.5 IMD) for both `job.open@job-1` and `job.continue@job-1` in IMD; the Intake's `callbackGas` is 200,000; IMD reports symbol `IMD` and 18 decimals.

Simulated on the fork, with test balances written into the fork's IMD storage:

| Step | Observed |
| --- | --- |
| A 0.1 IMD wish, then a 0.5 IMD wish | first is held; the second seals the batch and the live Intake accepts `requestWithFailure` |
| The Intake's record of the request | payer and callback target are changeme, selector `onResult` (`0x4374622e`), failure hook `onFailure` (`0x5a0df71e`), not yet completed |
| Payment | exactly the price reached the Intake's payee; changeme's allowance to the Intake read 0 afterwards; the 0.1 IMD of change stayed as the newest receipt's credit |
| The Intake's own writer calls `complete` with a success | the callback was delivered and version 1 recorded. Since `onResult` reverts unless the Intake's record already says completed, this shows the live Intake marks completion before calling. The whole `complete` call used 186,807 gas. |
| A caller other than the Intake calls `onResult` | reverts `NotIntake` |
| `proveJobOnly` with a result document, then another full-price wish | head becomes Continue; the live Intake accepts the `job.continue` request |
| The writer reports status 2 | attempt recorded Failed (the whole `complete` call used 115,832 gas) |
| `skip` at once, then after one day | reverts `NotRecoverableYet`, then succeeds |
| `refund` of the unspent 0.1 IMD by its payer after a day | paid back exactly; changeme's IMD balance equals `openPool` (both 0) at the end |

This narrows several of the README's post-deployment observations (pricing, payer and callback fields, exact forwarding, zero residual allowance, completion before callback, delivery inside the stipend, refund balance deltas) to "seen on a fork". It does not replace them: whether the plane admits the real order body, what its result document contains, and how the job's site is published can only be seen in the requester's first paid round.

## 6. Checks run

- `forge build`: passes with solc 0.8.26.
- `forge test` with the verifier's fuzz seed (`0x6f1a…02ae`): 244 passed, 0 failed.
- `forge fmt --check`: passes.
- `forge build --sizes`: `Changeme` 24,457 runtime bytes, 24,561 init code bytes.
- Slither 0.11.6: the six rejecting detectors reported nothing on the tree before section 8. It was not available to re-run on the section 8 changes, which add no assembly, shift, `abi.encodePacked`, token pull from anyone but the caller, or storage pointer without an initial value.

## 7. Not done here

- No deployment, transaction, signature or paid order.
- No formal verification, and no fuzzing beyond the suite's 256 runs per fuzz test (5,000 for the differential check in section 2).
- The website is a later step of the release and was not reviewed.

## 8. Second review round: two fixes

An independent review of the accepted tree, by other contributors, reported one high and one medium finding and two low ones. Both of the first two reproduced and are fixed in `src/Changeme.sol`; section 4's "nothing found here needs a behaviour change" no longer stands for these two.

| Id | Severity | Finding | Answer |
| --- | --- | --- | --- |
| batch-r1 | high, fixed | A 0.1 IMD wish the Intake refuses, planted in the open round, is sent with the next payer's money: the request is refused whole and the price is not refunded. Reproduced with the reviewer's test (victim pays 0.5, loses 0.4, round skipped). | `contributeTo` binds a contribution to the round and receipt count the payer was shown (`BatchChanged()` otherwise) and lets a payer of the whole live quote leave named wishes out. `refund` and `_spendCredit` skip a wish left out, so its credit is never spent on a build without it and returns only to its payer. With the bound call the reviewer's test ends with nothing spent; with the planted receipt in `omit` it ends with the payer's wish built. `test/release/ReviewFixes.t.sol`, nine tests. |
| recovery-r4 | medium, fixed | A success proven late became the pool's parent again after a recovery candidate had been sent after it; `dispatch()` then spent a batch's credit on a continuation the plane refuses if the candidate left a newer job. Reproduced (`head()` mode 1, pool down by 0.5 IMD). | `_head()` returns `Continue` for a proven success only if no candidate is newer than it, else `Unknown`, as `recovery-r3` already did after a refusal. The pinned test that expected one pooled send here was rewritten. Three tests in `ReviewFixes.t.sol`, one in `RecoveryControl.t.sol`. |
| seal-count | low, not changed | The 50-receipt seal counts cancelled receipts, so a round can be sealed far below the price. | Reproduces; no IMD is at risk (credit stays refundable, `fundShortfall` still sends the round). Left as pinned: the workflow allows behaviour changes for high and medium findings only, and a bound on receipts per round is needed for loop gas, so the same setup stays reachable at a proportionally higher cost. |
| art-pin | low, not changed | `ReceiptArt.sol` is not the pinned bytes. | Section 2. Restoring the pinned line was tried and the verifier's static analysis rejected the build on it again. |

What remains after batch-r1 is in the README under "Review fixes": forwarded IMD cannot be returned; the unbound `contribute` is kept; a part-price joiner shares the risk of wishes added later; a refused batch is still skipped or retried whole (a retry that leaves wishes out did not fit the code size limit). These are for the requester to accept before deployment. The second-round fixes themselves have not had a further independent review at the time of writing.
