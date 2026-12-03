// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {Changeme} from "../../src/Changeme.sol";
import {ChangeReceipt} from "../../src/receipt/ChangeReceipt.sol";
import {IMDDouble} from "../doubles/IMDDouble.sol";
import {RevertingReceiver} from "../ChangeReceipt.t.sol";
import {LifecycleFixture} from "../lifecycle/Fixture.sol";

contract PaymentBoundariesTest is LifecycleFixture {
    function testReceiptAmountLimitRollsBackPullAndLeavesOriginalCreditRefundable() public {
        uint256 limit = type(uint128).max;
        intake.setPrice(OPEN, address(imd), type(uint256).max);
        contribute(ALICE, "first wish", MIN, false);
        imd.mint(BOB, limit + 1);
        uint256 initialBalance = imd.balanceOf(BOB);
        vm.prank(BOB);
        imd.approve(address(site), limit + 1);

        vm.expectRevert(abi.encodeWithSelector(ChangeReceipt.PaidTooLarge.selector, limit + 1));
        vm.prank(BOB);
        site.contribute("one wei too large", limit + 1, type(uint256).max);
        require(
            imd.balanceOf(BOB) == initialBalance && imd.allowance(BOB, address(site)) == limit + 1, "pull committed"
        );
        require(site.totalSupply() == 1 && site.round(1).wishCount == 1, "failed mint created a wish");
        require(site.nextRound() == 1 && site.openRound() == 1 && intake.nonce() == 0, "failed mint changed queue");
        require(site.availableFunding(1) == MIN && site.unspentContribution(1) == MIN, "old credit changed");
        account();

        contribute(BOB, "exactly at the limit", limit, false);
        vm.warp(block.timestamp + 1 days);
        vm.prank(BOB);
        require(site.refund(2) == limit && imd.balanceOf(BOB) == initialBalance, "maximum refund truncated");
        require(
            site.unspentContribution(1) == MIN && imd.allowance(BOB, address(site)) == 1, "unrelated credit or approval"
        );
        account();
    }

    function testDeclinedReceiptDeliveryRestoresApprovalAndRefundStaysWithPayer() public {
        RevertingReceiver receiver = new RevertingReceiver();
        contribute(ALICE, "first wish", MIN, false);
        vm.prank(ALICE);
        site.approve(BOB, 1);
        vm.expectRevert(abi.encodeWithSelector(RevertingReceiver.Nope.selector));
        vm.prank(BOB);
        site.safeTransferFrom(ALICE, address(receiver), 1, bytes("delivery"));
        require(site.ownerOf(1) == ALICE && site.getApproved(1) == BOB, "approval or ownership lost");
        require(site.balanceOf(ALICE) == 1 && site.balanceOf(address(receiver)) == 0, "failed transfer counted");

        vm.prank(BOB);
        site.transferFrom(ALICE, SPONSOR, 1);
        require(site.ownerOf(1) == SPONSOR && site.getApproved(1) == address(0), "approved transfer");
        vm.warp(block.timestamp + 1 days);
        vm.expectRevert(abi.encodeWithSelector(Changeme.NotContributor.selector, 1));
        vm.prank(SPONSOR);
        site.refund(1);
        vm.prank(ALICE);
        require(site.refund(1) == MIN && imd.balanceOf(ALICE) == 100 ether, "wrong refund beneficiary");
        account();
    }

    function testUnderapprovedRetryLeavesTimedOutRequestAndQueueIntact() public {
        contribute(ALICE, "build one", PRICE, true);
        bytes32 original = site.attempt(1).requestId;
        contribute(BOB, "build two", PRICE, false);
        vm.warp(block.timestamp + 1 days);
        vm.prank(SPONSOR);
        imd.approve(address(site), PRICE - 1);
        vm.expectRevert(
            abi.encodeWithSelector(IMDDouble.ERC20InsufficientAllowance.selector, address(site), PRICE - 1, PRICE)
        );
        vm.prank(SPONSOR);
        site.retry(JOB1, PRICE);
        require(site.activeAttempt() == 1 && site.recoveringRound() == 0, "failed retry closed active slot");
        require(
            site.attempt(1).status == Changeme.AttemptStatus.Pending && site.attemptOfRequest(original) == 1,
            "original changed"
        );
        require(
            site.totalSponsored() == 0 && intake.nonce() == 1 && site.availableFunding(2) == PRICE,
            "failed retry booked"
        );
        require(
            imd.balanceOf(SPONSOR) == 100 ether && imd.allowance(SPONSOR, address(site)) == PRICE - 1, "sponsor charged"
        );
        account();

        // The original request can still deliver, even after the failed retry at its deadline.
        bytes memory doc = document(JOB1);
        success(original, doc);
        site.proveJob(1, doc);
        version(1, 1, 1, original, JOB1);
        require(site.activeAttempt() == 2 && site.attempt(2).round == 2, "queued wish lost");
        order(CONTINUE, PRICE);
    }

    /// forge-config: default.fuzz.runs = 512
    function testFuzzEqualPaymentsShareDroppedPriceWithinOneWei(uint96 amountSeed, uint96 quoteSeed) public {
        uint256 amount = MIN + amountSeed % (5 ether);
        _checkEqualPayments(amount, 1 + quoteSeed % amount);
    }

    function testOneWeiJobAndMinimumSizePayments() public {
        _checkEqualPayments(MIN, 1);
    }

    function _checkEqualPayments(uint256 amount, uint256 quote) private {
        intake.setPrice(OPEN, address(imd), 2 * amount + 1);
        contribute(ALICE, "add blue", amount, false);
        contribute(BOB, "add green", amount, false);
        intake.setPrice(OPEN, address(imd), quote);
        require(site.dispatch(), "funded round stayed queued");
        order(OPEN, quote);

        uint256 earlier = site.unspentContribution(1);
        uint256 later = site.unspentContribution(2);
        require(earlier + later + quote == 2 * amount, "dust lost");
        require(earlier >= later && earlier - later == quote % 2, "unequal price shares");
        vm.warp(block.timestamp + 1 days);
        vm.prank(BOB);
        require(site.refund(2) == later, "later credit");
        vm.prank(ALICE);
        require(site.refund(1) == earlier, "earlier credit");
        require(imd.balanceOf(ALICE) == 100 ether - amount + earlier, "first payer debit");
        require(imd.balanceOf(BOB) == 100 ether - amount + later, "second payer debit");
        require(site.openPool() == 0 && site.attemptCount() == 1, "residual claim or order");
        account();
    }
}
