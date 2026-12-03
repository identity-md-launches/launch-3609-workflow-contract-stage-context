// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

// Changeme is a dependency-free Foundry project. These are the only forge-std
// interfaces and assertions the supplied WalletGas helper uses.
interface WalletGasVm {
    struct Log {
        bytes32[] topics;
        bytes data;
        address emitter;
    }

    function snapshotState() external returns (uint256);
    function revertToState(uint256 snapshot) external returns (bool);
    function revertToStateAndDelete(uint256 snapshot) external returns (bool);
    function recordLogs() external;
    function getRecordedLogs() external returns (Log[] memory);
    function prank(address sender) external;
}

abstract contract WalletGasTestBase {
    WalletGasVm internal constant vm = WalletGasVm(address(uint160(uint256(keccak256("hevm cheat code")))));

    function assertTrue(bool value, string memory message) internal pure {
        require(value, message);
    }

    function assertEq(bytes32 actual, bytes32 expected, string memory message) internal pure {
        require(actual == expected, message);
    }

    function assertEq(bytes memory actual, bytes memory expected, string memory message) internal pure {
        require(keccak256(actual) == keccak256(expected), message);
    }
}
