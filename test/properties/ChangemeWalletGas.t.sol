// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {LifecycleFixture} from "../lifecycle/Fixture.sol";
import {Changeme} from "../../src/Changeme.sol";
import {IERC721Receiver} from "../../src/receipt/ERC721.sol";
import {WalletGas} from "./WalletGas.sol";

contract WalletGasProbe is WalletGas {
    function check(address from, address target, bytes calldata data) external {
        assertSameAtWalletGas(from, target, data);
    }
}

contract ReceiptReceiver is IERC721Receiver {
    event Received(address indexed operator, address indexed from, uint256 id, bytes data);

    function onERC721Received(address operator, address from, uint256 id, bytes calldata data)
        external
        returns (bytes4)
    {
        emit Received(operator, from, id, data);
        return IERC721Receiver.onERC721Received.selector;
    }
}

contract ChangemeWalletGasTest is LifecycleFixture {
    WalletGasProbe private probe;

    function setUp() public override {
        super.setUp();
        probe = new WalletGasProbe();
    }

    function testWalletGasContributionThatCrossesTheQuote() public {
        contribute(ALICE, "first wish", MIN, false);
        probe.check(BOB, address(site), abi.encodeCall(site.contribute, ("second wish", PRICE - MIN, PRICE)));
        contribute(BOB, "second wish", PRICE - MIN, true);
        order(OPEN, PRICE);
    }

    function testWalletGasBoundContributionLeavingAWishOut() public {
        contribute(ALICE, "first wish", MIN, false);
        uint256[] memory omit = new uint256[](1);
        omit[0] = 1;
        bytes memory data = abi.encodeCall(site.contributeTo, ("second wish", PRICE, PRICE, 1, 1, omit));
        probe.check(BOB, address(site), data);
        vm.prank(BOB);
        (uint256 tokenId, bool sent) = site.contributeTo("second wish", PRICE, PRICE, 1, 1, omit);
        require(tokenId == 2 && sent, "bound contribution not sent");
        order(OPEN, PRICE);
    }

    function testWalletGasBoundContributionJoiningABatch() public {
        contribute(ALICE, "first wish", MIN, false);
        bytes memory data = abi.encodeCall(site.contributeTo, ("second wish", MIN, PRICE, 1, 1, new uint256[](0)));
        probe.check(BOB, address(site), data);
        vm.prank(BOB);
        (uint256 tokenId, bool sent) = site.contributeTo("second wish", MIN, PRICE, 1, 1, new uint256[](0));
        require(tokenId == 2 && !sent && site.availableFunding(1) == 2 * MIN, "bound join");
        account();
    }

    function testWalletGasDispatchAfterPriceDrop() public {
        contribute(BOB, "more sky", MIN, false);
        intake.setPrice(OPEN, address(imd), MIN);
        probe.check(SPONSOR, address(site), abi.encodeCall(site.dispatch, ()));
        require(site.dispatch(), "no open request");
        order(OPEN, MIN);
    }

    function testWalletGasProofThatSendsContinuation() public {
        bytes memory doc = document(JOB1);
        contribute(ALICE, "paint", PRICE, true);
        contribute(BOB, "add green", PRICE, false);
        success(site.attempt(1).requestId, doc);
        probe.check(SPONSOR, address(site), abi.encodeCall(site.proveJob, (1, doc)));
        site.proveJob(1, doc);
        require(site.activeAttempt() == 2, "no continuation");
        order(CONTINUE, PRICE);
    }

    function testWalletGasSealedRoundShortfall() public {
        contribute(ALICE, "paint", PRICE, true);
        contribute(BOB, "add green", PRICE, false);
        bytes memory doc = document(JOB1);
        success(site.attempt(1).requestId, doc);
        site.proveJobOnly(1, doc);
        intake.setPrice(CONTINUE, address(imd), PRICE + 1);
        probe.check(SPONSOR, address(site), abi.encodeCall(site.fundShortfall, (2, 1)));
        vm.prank(SPONSOR);
        site.fundShortfall(2, 1);
        require(site.totalSponsored() == 1, "missing one-wei top-up");
        order(CONTINUE, PRICE + 1);
    }

    function testWalletGasRetryAfterFailure() public {
        contribute(ALICE, "paint", PRICE, true);
        failure(site.attempt(1).requestId, 2);
        vm.warp(block.timestamp + 1 days);
        probe.check(SPONSOR, address(site), abi.encodeCall(site.retry, (JOB1, PRICE)));
        vm.prank(SPONSOR);
        uint256 id = site.retry(JOB1, PRICE);
        require(id == 2 && site.attempt(id).sponsor == SPONSOR, "missing sponsored retry");
        order(CONTINUE, PRICE);
    }

    function testWalletGasRefundToOriginalPayer() public {
        contribute(ALICE, "paint", MIN, false);
        vm.prank(ALICE);
        site.transferFrom(ALICE, BOB, 1);
        vm.warp(block.timestamp + 1 days);
        probe.check(ALICE, address(site), abi.encodeCall(site.refund, (1)));
        vm.prank(ALICE);
        require(site.refund(1) == MIN && imd.balanceOf(ALICE) == 100 ether, "refund missing");
        account();
    }

    function testWalletGasSafeTransferWithAndWithoutData() public {
        ReceiptReceiver receiver = new ReceiptReceiver();
        contribute(ALICE, "paint", MIN, false);
        vm.prank(ALICE);
        site.approve(BOB, 1);
        bytes memory shortCall =
            abi.encodeWithSignature("safeTransferFrom(address,address,uint256)", ALICE, receiver, 1);
        bytes memory longCall =
            abi.encodeWithSignature("safeTransferFrom(address,address,uint256,bytes)", ALICE, receiver, 1, hex"cafe");
        probe.check(BOB, address(site), shortCall);
        probe.check(BOB, address(site), longCall);
        vm.prank(BOB);
        site.safeTransferFrom(ALICE, address(receiver), 1, hex"cafe");
        require(site.ownerOf(1) == address(receiver), "receipt not delivered");
    }

    function testWalletGasWriterDeliversSuccess() public {
        contribute(ALICE, "paint", PRICE, true);
        bytes32 request = site.attempt(1).requestId;
        bytes32 hash = keccak256(document(JOB1));
        probe.check(
            WRITER,
            address(intake),
            abi.encodeCall(intake.complete, (request, 0, hash, URI, abi.encode(request, hash, URI)))
        );
        success(request, document(JOB1));
        require(site.versionCount() == 1 && site.attempt(1).resultHash == hash, "version missing");
    }

    function testWalletGasWriterDeliversFailure() public {
        contribute(ALICE, "paint", PRICE, true);
        bytes32 request = site.attempt(1).requestId;
        bytes memory args = abi.encode(request, uint8(2), keccak256("fixture failure"), uint16(0), uint16(0), bytes(""));
        probe.check(WRITER, address(intake), abi.encodeCall(intake.complete, (request, 2, bytes32(0), "", args)));
        failure(request, 2);
        require(site.attempt(1).status == Changeme.AttemptStatus.Failed, "failure missing");
    }
}
