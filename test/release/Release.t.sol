// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {Changeme} from "../../src/Changeme.sol";
import {IntakeBinding} from "../../src/protocol/IntakeBinding.sol";

interface ReleaseVm {
    function chainId(uint256 id) external;
    function deal(address account, uint256 balance) external;
    function prank(address sender) external;
}

/// @notice Stands in for the launch factory: one CREATE2 from the init code as built.
contract ReleaseFactory {
    function deploy(bytes memory code, bytes32 salt) external returns (address created) {
        assembly ("memory-safe") {
            created := create2(0, add(code, 32), mload(code), salt)
        }
        require(created != address(0) && created.code.length != 0, "constructor failed");
    }
}

/// @notice What the launch relies on: one contract, no constructor arguments, no owner, deployable
/// on a chain where neither the Intake nor IMD exists yet, and inert until both do.
contract ReleaseTest {
    ReleaseVm internal constant vm = ReleaseVm(address(uint160(uint256(keccak256("hevm cheat code")))));
    address internal constant INTAKE = 0xa43e6F75ee006411F79Ac1C84120606C2330DE82;
    address internal constant IMD = 0xD34a99Bc0f67aE1bbd63C660e6d0b0dd03E263B7;
    bytes32 internal constant SALT = keccak256("changeme release rehearsal");

    ReleaseFactory internal factory;
    Changeme internal site;

    function setUp() public {
        vm.chainId(1);
        factory = new ReleaseFactory();
        site = Changeme(factory.deploy(type(Changeme).creationCode, SALT));
    }

    function testDeploysFromAFactoryWithNoArgumentsOnAnEmptyChain() public view {
        // Nothing the contract depends on exists here, as in the launch's constructor rehearsal.
        require(INTAKE.code.length == 0 && IMD.code.length == 0, "chain is not empty");
        bytes32 digest =
            keccak256(abi.encodePacked(bytes1(0xff), address(factory), SALT, keccak256(type(Changeme).creationCode)));
        require(address(site) == address(uint160(uint256(digest))), "address is not the init code's alone");
        require(keccak256(bytes(site.name())) == keccak256("changeme"), "name");
        require(keccak256(bytes(site.symbol())) == keccak256("CHANGE"), "symbol");
        require(site.totalSupply() == 0, "supply at deployment");
        require(site.openRound() == 1 && site.nextRound() == 1, "first round");
        require(site.versionCount() == 0 && site.attemptCount() == 0 && site.activeAttempt() == 0, "history");
        require(site.openPool() == 0 && site.totalContributed() == 0 && site.totalSpent() == 0, "ledger");
    }

    function testFixedValuesMatchTheBrief() public view {
        require(IntakeBinding.INTAKE == INTAKE, "Intake");
        require(IntakeBinding.IMD == IMD, "IMD");
        require(IntakeBinding.CHAIN_ID == 1, "chain");
        // Action ids are the text right-padded with zeros, never a hash.
        require(
            IntakeBinding.JOB_OPEN == 0x6a6f622e6f70656e406a6f622d31000000000000000000000000000000000000, "job.open"
        );
        require(
            IntakeBinding.JOB_CONTINUE == 0x6a6f622e636f6e74696e7565406a6f622d310000000000000000000000000000,
            "job.continue"
        );
        require(site.MIN_ENTRY() == 0.1 ether, "minimum");
        require(site.RECOVERY_DELAY() == 1 days, "delay");
        require(site.MAX_ROUND_WISHES() == 50, "batch size");
        require(Changeme.onResult.selector == 0x4374622e, "result callback");
        require(Changeme.onFailure.selector == 0x5a0df71e, "failure callback");
    }

    /// @dev The launch floor's scan: from the start or a JUMPDEST up to a terminating opcode.
    function testRuntimeFitsAndHasNoDelegatecallCallcodeOrSelfdestruct() public view {
        bytes memory code = address(site).code;
        require(code.length != 0 && code.length <= 24_576, "EIP-170");
        require(type(Changeme).creationCode.length <= 49_152, "EIP-3860");
        bool reachable = true;
        for (uint256 j; j < code.length; ++j) {
            uint8 op = uint8(code[j]);
            if (op == 0x5b) reachable = true;
            if (op >= 0x60 && op <= 0x7f) {
                j += op - 0x5f;
                continue;
            }
            if (reachable) require(op != 0xf4 && op != 0xf2 && op != 0xff, "forbidden opcode");
            if (op == 0x00 || op == 0x56 || op == 0xf3 || op == 0xfd || op == 0xfe || op == 0xff) reachable = false;
        }
    }

    function testHasNoOwnerAdminPauseUpgradeFeeOrRoyaltySurface() public {
        string[14] memory signatures = [
            "owner()",
            "transferOwnership(address)",
            "renounceOwnership()",
            "acceptOwnership()",
            "admin()",
            "pause()",
            "unpause()",
            "paused()",
            "upgradeTo(address)",
            "upgradeToAndCall(address,bytes)",
            "initialize()",
            "withdraw()",
            "setIntake(address)",
            "royaltyInfo(uint256,uint256)"
        ];
        for (uint256 i; i < signatures.length; ++i) {
            bytes memory call = abi.encodePacked(bytes4(keccak256(bytes(signatures[i]))), uint256(1), uint256(1));
            vm.prank(address(factory));
            (bool ok,) = address(site).call(call);
            require(!ok, signatures[i]);
        }
        require(site.supportsInterface(0x01ffc9a7), "ERC-165");
        require(site.supportsInterface(0x80ac58cd), "ERC-721");
        require(site.supportsInterface(0x5b5e139f), "ERC-721 metadata");
        require(!site.supportsInterface(0x2a55205a), "no ERC-2981 royalty");
    }

    function testFactoryHoldsNothingAndNoPrivilege() public {
        require(site.balanceOf(address(factory)) == 0, "factory holds a receipt");
        // The factory is one more caller: nothing to recover, nothing to refund.
        vm.prank(address(factory));
        (bool ok, bytes memory reason) = address(site).call(abi.encodeCall(Changeme.skip, ()));
        require(!ok && bytes4(reason) == Changeme.NothingToRecover.selector, "skip");
        vm.prank(address(factory));
        (ok, reason) = address(site).call(abi.encodeCall(Changeme.refund, (1)));
        require(!ok && bytes4(reason) == Changeme.NotContributor.selector, "refund");
        // Nor may it speak for the Intake.
        vm.prank(address(factory));
        (ok, reason) = address(site).call(abi.encodeCall(Changeme.onResult, (bytes32(uint256(1)), bytes32(0), "")));
        require(!ok && bytes4(reason) == IntakeBinding.NotIntake.selector, "callback");
    }

    function testRejectsEtherAndUnknownCalls() public {
        vm.deal(address(this), 1 ether);
        (bool ok,) = address(site).call{value: 1}("");
        require(!ok, "accepted ether");
        (ok,) = address(site).call("");
        require(!ok, "empty call");
        (ok,) = address(site).call(hex"deadbeef");
        require(!ok, "unknown selector");
        require(address(site).balance == 0, "holds ether");
    }

    /// @dev The constructor checks nothing outside; the first use does. No wish is taken, and no
    /// receipt minted, while the Intake cannot quote.
    function testFirstUseFailsClosedUntilTheIntakeQuotes() public {
        (bool ok, bytes memory reason) =
            address(site).call(abi.encodeCall(Changeme.contribute, ("make it blue", 0.5 ether, 0.5 ether)));
        require(!ok, "took a wish without a quote");
        require(
            keccak256(reason)
                == keccak256(abi.encodeWithSelector(Changeme.PriceUnavailable.selector, IntakeBinding.JOB_OPEN)),
            "reason"
        );
        require(site.totalSupply() == 0, "minted");
        require(!site.dispatch(), "dispatched");
        (ok, reason) = address(site).call(abi.encodeCall(Changeme.retry, ("", 0.5 ether)));
        require(!ok && bytes4(reason) == Changeme.PriceUnavailable.selector, "retry");
        (ok, reason) = address(site).call(abi.encodeCall(Changeme.fundShortfall, (1, 0.5 ether)));
        require(!ok && bytes4(reason) == Changeme.ShortfallUnavailable.selector, "shortfall");
    }

    function testOffMainnetNothingIsOrdered() public {
        vm.chainId(11155111);
        (bool ok, bytes memory reason) =
            address(site).call(abi.encodeCall(Changeme.contribute, ("make it blue", 0.5 ether, 0.5 ether)));
        require(!ok && bytes4(reason) == Changeme.PriceUnavailable.selector, "ordered off chain 1");
        require(!site.dispatch(), "dispatched off chain 1");
    }
}
