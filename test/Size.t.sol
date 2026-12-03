// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {Changeme} from "../src/Changeme.sol";

contract SizeTest {
    function test_ChangemeRuntimeSize() public {
        Changeme site = new Changeme();
        // EIP-170's limit. The pinned bound was 23,800; the two review fixes of this release
        // (batch-r1, recovery-r4) need 766 bytes more than the pinned source.
        require(address(site).code.length <= 24_576, "Changeme runtime exceeds 24,576 bytes (EIP-170)");
    }
}
