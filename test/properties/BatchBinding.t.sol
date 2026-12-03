// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {Changeme} from "../../src/Changeme.sol";
import {LifecycleFixture} from "../lifecycle/Fixture.sol";

/// @notice Edges of the bound contribution (`contributeTo`, batch-r1) that the release's own tests
/// leave open: a wish left out and then refunded before its batch is sent, a batch whose every wish
/// ends up out, an omission undone by a later failure in the same call, and a binding raced by a refund.
contract BatchBindingTest is LifecycleFixture {
    string internal constant PLANTED = "add a pond";
    string internal constant HONEST = "add a moon";

    function one(uint256 tokenId) private pure returns (uint256[] memory list) {
        list = new uint256[](1);
        list[0] = tokenId;
    }

    function credit(uint256 tokenId) private view returns (uint256 remaining, bool cancelled) {
        (remaining,, cancelled) = site.creditOf(tokenId);
    }

    function has(bytes memory body, bytes memory fragment) private pure returns (bool) {
        for (uint256 i; i + fragment.length <= body.length; ++i) {
            uint256 j;
            while (j < fragment.length && body[i + j] == fragment[j]) ++j;
            if (j == fragment.length) return true;
        }
        return false;
    }

    /// Round 1 is building. Round 2 holds a planted 0.1 IMD wish (token 2) and BOB's whole-quote wish
    /// (token 3) that leaves it out, so round 2 is sealed and waits.
    function sealBehindRunningBuild() private {
        contribute(ALICE, "add a sky", PRICE, true);
        contribute(SPONSOR, PLANTED, MIN, false);
        vm.prank(BOB);
        (uint256 tokenId, bool sent) = site.contributeTo(HONEST, PRICE, PRICE, 2, 1, one(2));
        require(tokenId == 3 && !sent && site.openRound() == 3, "round 2 sealed and waiting");
        require(site.availableFunding(2) == PRICE, "only BOB's credit is spendable");
        account();
    }

    /// Refunding a wish that was left out must not count it as cancelled a second time: round 2 still
    /// holds one live wish and must be sent with it. Counted twice, the round reads as all-cancelled
    /// and is retired, and BOB's whole-quote wish is never built.
    function testRefundOfAWishLeftOutDoesNotCancelItsBatchAgain() public {
        sealBehindRunningBuild();
        vm.warp(block.timestamp + 1 days);
        vm.prank(SPONSOR);
        require(site.refund(2) == MIN, "planted credit returns whole");
        (uint256 left, bool cancelled) = credit(2);
        require(left == 0 && cancelled, "refunded wish");
        require(site.availableFunding(2) == PRICE, "the refund touched the batch's spendable credit");

        success(site.attempt(1).requestId, document(JOB1));
        site.proveJob(1, document(JOB1));
        require(site.activeAttempt() == 2 && site.attempt(2).round == 2, "round 2 not sent");
        require(has(intake.lastBody(), bytes(HONEST)) && !has(intake.lastBody(), bytes(PLANTED)), "request wishes");
        order(CONTINUE, PRICE);
        (left,) = credit(3);
        require(left == 0 && site.openPool() == 0, "BOB alone paid the quote");
    }

    /// Every wish of a sealed batch out: the one left out, then the payer's own refunded. The batch is
    /// retired without a request and nobody's IMD is spent.
    function testBatchWithEveryWishOutIsRetiredWithoutARequest() public {
        sealBehindRunningBuild();
        vm.warp(block.timestamp + 1 days);
        vm.prank(BOB);
        require(site.refund(3) == PRICE, "BOB's credit");
        require(site.availableFunding(2) == 0, "spendable credit after the last live wish left");
        success(site.attempt(1).requestId, document(JOB1));
        site.proveJob(1, document(JOB1));
        require(site.round(2).state == Changeme.RoundState.Skipped, "empty batch not retired");
        require(site.attemptCount() == 1 && site.activeAttempt() == 0 && site.totalSpent() == PRICE, "paid for nothing");
        vm.prank(SPONSOR);
        require(site.refund(2) == MIN, "credit of the wish left out after retirement");
        require(site.openPool() == 0 && imd.balanceOf(address(site)) == 0, "IMD left behind");
        account();
    }

    /// The omission is part of the call: when the contribution fails later in it, the wish stays in.
    function testOmissionIsUndoneWhenTheContributionFails() public {
        contribute(ALICE, PLANTED, MIN, false);
        vm.prank(BOB);
        vm.expectRevert(abi.encodeWithSelector(Changeme.PriceAboveMax.selector, PRICE, PRICE - 1));
        site.contributeTo(HONEST, PRICE, PRICE - 1, 1, 1, one(1));

        vm.prank(BOB);
        (bool ok,) = address(site).call(abi.encodeCall(site.contributeTo, ("ADD A MOON", PRICE, PRICE, 1, 1, one(1))));
        require(!ok, "an invalid wish was accepted");

        intake.setPrice(OPEN, address(imd), 0);
        vm.prank(BOB);
        vm.expectRevert(abi.encodeWithSelector(Changeme.PriceUnavailable.selector, OPEN));
        site.contributeTo(HONEST, PRICE, PRICE, 1, 1, one(1));
        intake.setPrice(OPEN, address(imd), PRICE);

        (uint256 left, bool cancelled) = credit(1);
        require(left == MIN && !cancelled && site.availableFunding(1) == MIN, "a failed call left the wish out");
        require(site.totalSupply() == 1 && imd.balanceOf(BOB) == 100 ether, "a failed call took something");
        account();
    }

    /// The payer binds to round 1 with one receipt and names it to leave out; its payer refunds it in
    /// the same block, first. The bound call is refused whole (no IMD taken); sent again without the
    /// omission, it is built alone. See .imd-findings.json (info): `_omit` could skip a wish that is
    /// already out instead of refusing the whole contribution.
    function testRefundRacingAnOmissionRefusesTheBoundCallWithoutLoss() public {
        contribute(ALICE, PLANTED, MIN, false);
        vm.warp(block.timestamp + 1 days);
        vm.prank(ALICE);
        site.refund(1);
        vm.prank(BOB);
        vm.expectRevert(abi.encodeWithSelector(Changeme.CannotOmit.selector, 1));
        site.contributeTo(HONEST, PRICE, PRICE, 1, 1, one(1));
        require(imd.balanceOf(BOB) == 100 ether && site.totalSupply() == 1, "refused call took IMD");

        vm.prank(BOB);
        (uint256 tokenId, bool sent) = site.contributeTo(HONEST, PRICE, PRICE, 1, 1, new uint256[](0));
        require(tokenId == 2 && sent, "not sent");
        require(has(intake.lastBody(), bytes(HONEST)) && !has(intake.lastBody(), bytes(PLANTED)), "request wishes");
        order(OPEN, PRICE);
    }

    /// Leaving out costs the whole live quote from the payer, at exactly the quote and not one wei under,
    /// and the quote is the one in force when the call runs, with others' credit not counted.
    function testOmissionBoundaryIsTheLiveQuoteToTheWei() public {
        contribute(ALICE, PLANTED, 0.4 ether, false);
        intake.setPrice(OPEN, address(imd), 0.3 ether);
        vm.prank(BOB);
        vm.expectRevert(abi.encodeWithSelector(Changeme.OmitNeedsFullPrice.selector));
        site.contributeTo(HONEST, 0.3 ether - 1, type(uint256).max, 1, 1, one(1));
        vm.prank(BOB);
        (uint256 tokenId, bool sent) = site.contributeTo(HONEST, 0.3 ether, type(uint256).max, 1, 1, one(1));
        require(tokenId == 2 && sent, "exactly the quote must be enough");
        order(OPEN, 0.3 ether);
        (uint256 left, bool cancelled) = credit(1);
        require(left == 0.4 ether && cancelled, "planted credit untouched");
        (left,) = credit(2);
        require(left == 0, "payer pays the quote");
    }
}
