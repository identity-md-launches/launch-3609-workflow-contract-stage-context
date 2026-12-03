// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {Changeme} from "../../src/Changeme.sol";
import {ChangeReceipt} from "../../src/receipt/ChangeReceipt.sol";
import {LifecycleFixture} from "../lifecycle/Fixture.sol";

/// @dev The model books IMD from the user's instruction, the applicable Intake quote,
/// and refunds paid back. It never uses Changeme's accounting totals to update itself.
contract ChangemeHandler is LifecycleFixture {
    struct Receipt {
        address payer;
        address holder;
        uint256 paid;
        uint256 round;
        uint256 deadline;
        bool refunded;
        bool cancelled;
        bool omitted;
    }

    struct Build {
        uint256 round;
        uint256 attempt;
        bytes32 request;
        bytes32 documentHash;
        bool proven;
    }

    enum Action {
        AddWish,
        Transfer,
        Refund,
        Donate,
        Reprice,
        Dispatch,
        TopUp,
        Complete,
        Prove,
        AdvanceTime,
        Retry,
        Skip,
        ContributeTo
    }

    address[3] private actors = [ALICE, BOB, SPONSOR];
    mapping(address => uint256) private wallet;
    mapping(address => uint256) private nfts;
    // Spendable credit of a batch: its live (not cancelled) wishes. Credit of a wish a whole-quote
    // payer left out (batch-r1) is still owed to its payer but is kept apart in omittedCredit.
    mapping(uint256 => uint256) private roundCredit;
    mapping(uint256 => uint256) private omittedCredit;
    uint256 private omissions;
    Receipt[] private receipts;
    Build[] private builds;
    uint256 private deposits;
    uint256 private refunds;
    uint256 private sponsors;
    uint256 private fees;
    uint256 private donations;
    uint256 private orders;

    error UnexpectedActionFailure(Action action, bytes reason);
    bool private failed;
    Action private failedAction;
    bytes private failureData;

    function setUp() public override {
        super.setUp();
        for (uint256 i; i < actors.length; ++i) {
            wallet[actors[i]] = imd.balanceOf(actors[i]);
        }
        // Start with a pending order, refundable change in its batch, and a separately funded batch.
        _add(ALICE, PRICE + MIN);
        _add(BOB, MIN);
        _add(SPONSOR, PRICE - MIN);
    }

    // Only this selector is targeted. Keep a failure visible to the invariant even
    // when Foundry is configured to discard handler reverts.
    function step(uint8 choice, uint96 who, uint96 seed) external {
        // A raw enum argument out of range would revert in decoding and only count as a discard.
        Action action = Action(choice % (uint8(type(Action).max) + 1));
        try this.perform(action, actors[who % 3], seed) {}
        catch (bytes memory reason) {
            failed = true;
            failedAction = action;
            failureData = reason;
        }
    }

    function perform(Action action, address actor, uint96 seed) external {
        if (action == Action.AddWish) {
            _add(actor, MIN + seed % (0.7 ether));
        } else if (action == Action.Transfer) {
            _transfer(seed % receipts.length, actor);
        } else if (action == Action.Refund) {
            _requestRefund(seed % receipts.length, actor);
        } else if (action == Action.Donate) {
            uint256 amount = 1 + seed % MIN;
            vm.prank(actor);
            require(imd.transfer(address(site), amount), "direct IMD transfer");
            wallet[actor] -= amount;
            donations += amount;
        } else if (action == Action.Reprice) {
            intake.setPrice(seed % 2 == 0 ? OPEN : CONTINUE, address(imd), 1 + (seed / 2) % (1 ether));
        } else if (action == Action.Dispatch) {
            uint256 roundId = site.nextRound();
            if (site.dispatch()) _bookOrder(roundId, address(0), 0);
        } else if (action == Action.TopUp) {
            _topUp(actor);
        } else if (action == Action.Complete) {
            _complete(seed);
        } else if (action == Action.Prove) {
            _prove(seed);
        } else if (action == Action.AdvanceTime) {
            vm.warp(block.timestamp + 1 + seed % (2 days));
        } else if (action == Action.Retry) {
            _retry(actor);
        } else if (action == Action.ContributeTo) {
            _addBound(actor, seed);
        } else {
            _skip();
        }
    }

    function _add(address payer, uint256 amount) private {
        uint256 roundId = site.openRound();
        vm.prank(payer);
        (uint256 id, bool sent) = site.contribute(_wishText(receipts.length + 1), amount, type(uint256).max);
        _minted(payer, amount, roundId, id, sent);
    }

    /// @dev The bound entry point (batch-r1). One in five calls binds a stale receipt count and must
    /// be refused whole. Otherwise it may leave live wishes of the open round out, which is allowed
    /// only when the payment alone reaches the admission quote.
    function _addBound(address payer, uint96 seed) private {
        uint256 roundId = site.openRound();
        Changeme.Round memory r = site.round(roundId);
        string memory wish = _wishText(receipts.length + 1);
        if (seed % 5 == 0) {
            vm.prank(payer);
            _refused(
                abi.encodeCall(
                    site.contributeTo,
                    (wish, MIN, type(uint256).max, roundId, r.wishCount + 1 + seed % 3, new uint256[](0))
                ),
                abi.encodeWithSelector(Changeme.BatchChanged.selector)
            );
            return;
        }
        uint256 quote = _admissionQuote();
        uint256 amount = (seed >> 4) % 2 == 0 ? MIN + (seed >> 8) % (0.7 ether) : (quote < MIN ? MIN : quote);
        uint256[] memory omit = new uint256[](r.wishCount);
        uint256 n;
        for (uint256 i; i < r.wishCount; ++i) {
            uint256 id = r.firstToken + i;
            if (!receipts[id - 1].cancelled && (seed >> (40 + i % 50)) & 1 == 1) omit[n++] = id;
        }
        assembly ("memory-safe") {
            mstore(omit, n)
        }
        if (n != 0 && amount < quote) {
            vm.prank(payer);
            _refused(
                abi.encodeCall(site.contributeTo, (wish, amount, type(uint256).max, roundId, r.wishCount, omit)),
                abi.encodeWithSelector(Changeme.OmitNeedsFullPrice.selector)
            );
            return;
        }
        vm.prank(payer);
        (uint256 tokenId, bool sent) = site.contributeTo(wish, amount, type(uint256).max, roundId, r.wishCount, omit);
        for (uint256 i; i < n; ++i) {
            Receipt storage o = receipts[omit[i] - 1];
            uint256 credit = site.unspentContribution(omit[i]);
            require(credit == o.paid, "credit of a wish left out was spent");
            o.cancelled = true;
            o.omitted = true;
            roundCredit[roundId] -= credit;
            omittedCredit[roundId] += credit;
            ++omissions;
        }
        _minted(payer, amount, roundId, tokenId, sent);
    }

    /// @dev The documented admission quote: open while no head exists, continue after one; before the
    /// first version an unknown head needs the larger of both.
    function _admissionQuote() private view returns (uint256 quote) {
        (Changeme.HeadMode mode,) = site.head();
        uint256 open = intake.priceOf(OPEN, address(imd));
        uint256 cont = intake.priceOf(CONTINUE, address(imd));
        quote = mode == Changeme.HeadMode.Open ? open : cont;
        if (mode == Changeme.HeadMode.Unknown && site.versionCount() == 0 && open > quote) quote = open;
    }

    /// @dev A distinct, fixed-width wish per receipt, so a request body can be searched for each.
    function _wishText(uint256 id) private pure returns (string memory) {
        bytes memory w = bytes("wish 0000x");
        for (uint256 i; i < 4; ++i) {
            w[8 - i] = bytes1(uint8(48 + id % 10));
            id /= 10;
        }
        return string(w);
    }

    function _has(bytes memory body, bytes memory fragment) private pure returns (bool) {
        for (uint256 i; i + fragment.length <= body.length; ++i) {
            uint256 j;
            while (j < fragment.length && body[i + j] == fragment[j]) ++j;
            if (j == fragment.length) return true;
        }
        return false;
    }

    function _minted(address payer, uint256 amount, uint256 roundId, uint256 id, bool sent) private {
        receipts.push(Receipt(payer, payer, amount, roundId, block.timestamp + 1 days, false, false, false));
        require(id == receipts.length, "nonsequential mint");
        wallet[payer] -= amount;
        nfts[payer]++;
        deposits += amount;
        roundCredit[roundId] += amount;
        if (sent) _bookOrder(roundId, address(0), 0);
    }

    function _bookOrder(uint256 roundId, address sponsor, uint256 topUp) private {
        Changeme.Attempt memory a = site.attempt(++orders);
        uint256 price = intake.priceOf(intake.lastAction(), address(imd));
        require(a.round == roundId && a.sponsor == sponsor, "order charged to wrong party or round");
        require(
            a.paid == price && intake.lastAmount() == price && intake.allowanceAtPull() == price, "quote or approval"
        );
        require(site.attemptOfRequest(a.requestId) == orders, "request linkage");
        fees += price;
        sponsors += topUp;
        if (topUp != 0) wallet[sponsor] -= topUp;
        roundCredit[roundId] -= price - topUp;
        // The request carries exactly the batch's live wishes: none refunded or left out, none missing.
        Changeme.Round memory r = site.round(roundId);
        bytes memory body = intake.lastBody();
        for (uint256 i; i < r.wishCount; ++i) {
            uint256 t = r.firstToken + i;
            require(_has(body, bytes(_wishText(t))) == !receipts[t - 1].cancelled, "request carries the wrong wishes");
        }
    }

    function _transfer(uint256 index, address recipient) private {
        Receipt storage r = receipts[index];
        vm.prank(r.holder);
        site.transferFrom(r.holder, recipient, index + 1);
        nfts[r.holder]--;
        nfts[recipient]++;
        r.holder = recipient;
    }

    function _requestRefund(uint256 index, address caller) private {
        Receipt storage r = receipts[index];
        bytes memory expected;
        if (caller != r.payer) {
            expected = abi.encodeWithSelector(Changeme.NotContributor.selector, index + 1);
        } else if (block.timestamp < r.deadline) {
            expected = abi.encodeWithSelector(Changeme.RefundNotReady.selector, index + 1, r.deadline);
        } else {
            _redeem(index);
            return;
        }
        vm.prank(caller);
        _refused(abi.encodeCall(site.refund, (index + 1)), expected);
    }

    /// @dev Not vm.expectRevert: inside a handler a mismatch there reverts the whole step, which the
    /// invariant runner only counts as a discarded call. Here it is recorded as a failure.
    function _refused(bytes memory data, bytes memory expected) private {
        (bool ok, bytes memory err) = address(site).call(data);
        require(!ok, "call that must be refused succeeded");
        require(keccak256(err) == keccak256(expected), "call refused for the wrong reason");
    }

    function _redeem(uint256 index) private {
        Receipt storage r = receipts[index];
        uint256 outstanding = site.unspentContribution(index + 1);
        if (outstanding == 0) {
            vm.prank(r.payer);
            _refused(
                abi.encodeCall(site.refund, (index + 1)), abi.encodeWithSelector(Changeme.NoCredit.selector, index + 1)
            );
            return;
        }
        bool cancelled = r.cancelled || site.round(r.round).state != Changeme.RoundState.Built;
        vm.prank(r.payer);
        uint256 amount = site.refund(index + 1);
        require(amount == outstanding && !r.refunded, "refund amount or repetition");
        require(!r.omitted || amount == r.paid, "credit of a wish left out was spent");
        r.refunded = true;
        r.cancelled = cancelled;
        refunds += amount;
        wallet[r.payer] += amount;
        if (r.omitted) omittedCredit[r.round] -= amount;
        else roundCredit[r.round] -= amount;
    }

    function _topUp(address payer) private {
        uint256 roundId = site.nextRound();
        if (site.activeAttempt() != 0 || roundId >= site.openRound() || roundCredit[roundId] == 0) return;
        (Changeme.HeadMode mode,) = site.head();
        if (mode > Changeme.HeadMode.Continue) return;
        uint256 price = intake.priceOf(mode == Changeme.HeadMode.Open ? OPEN : CONTINUE, address(imd));
        if (price <= roundCredit[roundId]) return;
        uint256 gap = price - roundCredit[roundId];
        vm.prank(payer);
        site.fundShortfall(roundId, gap);
        _bookOrder(roundId, payer, gap);
    }

    function _complete(uint96 seed) private {
        uint256 id = 1 + seed % orders;
        if ((seed / 256) % 2 == 0) id = orders;
        Changeme.Attempt memory a = site.attempt(id);
        (,,, bool completed) = intake.requests(a.requestId);
        if (completed) return;
        uint256 outcome = (seed / 2) % 4;
        if (outcome < 2) {
            bool eligible = a.status == Changeme.AttemptStatus.Pending
                && (site.activeAttempt() == id || site.recoveringRound() == a.round);
            bytes memory doc = document(_jobId(id));
            success(a.requestId, doc);
            if (eligible) builds.push(Build(a.round, id, a.requestId, keccak256(doc), false));
        } else {
            failure(a.requestId, uint8(outcome - 1));
        }
    }

    function _jobId(uint256 attemptId) private pure returns (string memory) {
        bytes memory id = bytes(JOB1);
        bytes16 digits = "0123456789abcdef";
        for (uint256 i; i < 12; ++i) {
            id[35 - i] = digits[attemptId & 15];
            attemptId >>= 4;
        }
        return string(id);
    }

    function _prove(uint256 seed) private {
        if (builds.length == 0) return;
        Build storage b = builds[seed % builds.length];
        if (b.proven) return;
        uint256 roundId = site.nextRound();
        uint256 before = site.attemptCount();
        // proveJob also sends the next waiting batch when it can; proveJobOnly never does.
        if ((seed >> 8) % 2 == 0) site.proveJobOnly(b.attempt, document(_jobId(b.attempt)));
        else site.proveJob(b.attempt, document(_jobId(b.attempt)));
        b.proven = true;
        if (site.attemptCount() != before) _bookOrder(roundId, address(0), 0);
    }

    function _retry(address payer) private {
        (Changeme.HeadMode mode,) = site.head();
        uint256 id = site.activeAttempt();
        uint256 roundId = site.recoveringRound();
        if (id != 0) {
            Changeme.Attempt memory a = site.attempt(id);
            if (block.timestamp < a.sentAt + 1 days) return;
            roundId = a.round;
        } else if (roundId == 0) {
            if (mode != Changeme.HeadMode.Unknown) return;
            roundId = site.nextRound();
        }

        Changeme.Round memory r = site.round(roundId);
        for (uint256 i; i < r.wishCount; ++i) {
            if (receipts[r.firstToken + i - 1].cancelled) continue;
            string memory parent = mode == Changeme.HeadMode.Unknown ? JOB3 : "";
            uint256 quote = intake.priceOf(mode == Changeme.HeadMode.Open ? OPEN : CONTINUE, address(imd));
            vm.prank(payer);
            site.retry(parent, quote);
            _bookOrder(roundId, payer, quote);
            return;
        }
    }

    function _skip() private {
        uint256 id = site.activeAttempt();
        if (id == 0 && site.recoveringRound() != 0) id = site.newestCandidate();
        if (id != 0 && block.timestamp >= site.attempt(id).sentAt + 1 days) site.skip();
    }

    function checkAccounting() external view {
        if (failed) revert UnexpectedActionFailure(failedAction, failureData);
        require(site.totalSupply() == receipts.length, "one receipt per wish");
        uint256 tail = site.openRound();
        require(site.nextRound() <= tail && tail <= receipts.length + 1, "queue bounds");
        uint256[] memory remaining = new uint256[](tail + 1);
        for (uint256 i; i < receipts.length; ++i) {
            Receipt storage r = receipts[i];
            uint256 id = i + 1;
            (uint256 credit, uint256 deadline, bool cancelled) = site.creditOf(id);
            require(deadline == r.deadline && cancelled == r.cancelled, "credit terms");
            require(credit <= r.paid && (!r.refunded || credit == 0), "spent or refunded twice");
            require(!r.omitted || r.refunded || credit == r.paid, "credit of a wish left out was spent");
            ChangeReceipt.Receipt memory original = site.receiptOf(id);
            require(original.contributor == r.payer && site.ownerOf(id) == r.holder, "receipt ownership");
            require(original.round == r.round && original.paid == r.paid, "receipt attribution");
            same(original.wish, _wishText(id));
            remaining[r.round] += credit;
        }
        uint256 owed;
        for (uint256 i = 1; i <= tail; ++i) {
            require(remaining[i] == roundCredit[i] + omittedCredit[i], "credit crossed a batch boundary");
            uint256 available = site.round(i).state == Changeme.RoundState.Open ? roundCredit[i] : 0;
            require(site.availableFunding(i) == available, "available funding");
            owed += remaining[i];
        }
        require(deposits + sponsors == owed + refunds + fees, "model cash flows");
        require(site.totalContributed() == deposits && site.totalRefunded() == refunds, "payer accounting");
        require(site.totalSponsored() == sponsors && site.totalSpent() == fees, "order accounting");
        require(site.openPool() == owed && imd.balanceOf(address(site)) == owed + donations, "IMD in custody");
        require(imd.balanceOf(PAYEE) == fees && imd.allowance(address(site), address(intake)) == 0, "Intake settlement");
        require(site.attemptCount() == orders && intake.nonce() == orders, "order count");
        for (uint256 i; i < actors.length; ++i) {
            address actor = actors[i];
            require(imd.balanceOf(actor) == wallet[actor], "payer balance");
            require(site.balanceOf(actor) == nfts[actor], "holder balance");
        }
        require(builds.length == site.versionCount(), "one version per winning completion");
        for (uint256 i; i < builds.length; ++i) {
            Build storage b = builds[i];
            (uint256 r, uint256 id, bytes32 request, bytes32 digest, string memory job) = site.version(i + 1);
            require(
                r == b.round && id == b.attempt && request == b.request && digest == b.documentHash, "version changed"
            );
            require(
                site.round(r).state == Changeme.RoundState.Built && site.round(r).version == i + 1, "build reopened"
            );
            same(job, b.proven ? _jobId(id) : "");
        }
    }

    function redeemAll() external {
        vm.warp(block.timestamp + 1 days);
        for (uint256 i; i < receipts.length; ++i) {
            _redeem(i);
        }
        require(site.openPool() == 0 && imd.balanceOf(address(site)) == donations, "credit cannot be redeemed");
    }
}

contract ChangemeInvariantTest {
    ChangemeHandler private handler;

    struct FuzzSelector {
        address addr;
        bytes4[] selectors;
    }

    function setUp() public {
        handler = new ChangemeHandler();
        handler.setUp();
    }

    function targetContracts() external view returns (address[] memory targets) {
        targets = new address[](1);
        targets[0] = address(handler);
    }

    function targetSelectors() external view returns (FuzzSelector[] memory targets) {
        bytes4[] memory actions = new bytes4[](1);
        actions[0] = handler.step.selector;
        targets = new FuzzSelector[](1);
        targets[0] = FuzzSelector(address(handler), actions);
    }

    /// forge-config: default.invariant.runs = 256
    /// forge-config: default.invariant.depth = 96
    function invariant_payerCreditReceiptsAndBuildHistory() public view {
        handler.checkAccounting();
    }

    function afterInvariant() public {
        handler.redeemAll();
        handler.checkAccounting();
    }
}
