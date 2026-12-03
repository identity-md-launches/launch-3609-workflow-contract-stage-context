// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {ReceiptArt} from "../../src/receipt/ReceiptArt.sol";

/// @notice Checks the one function this release changed, `ReceiptArt.base64`, whose tail mask is now
/// selected (0xff or 0xffff) instead of computed with a shift. The reference encoder below is written
/// independently in plain Solidity from RFC 4648, section 4.
contract Base64PatchTest {
    bytes internal constant ALPHABET = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";

    function _reference(bytes memory data) internal pure returns (bytes memory out) {
        out = new bytes(4 * ((data.length + 2) / 3));
        uint256 o;
        for (uint256 i; i < data.length; i += 3) {
            uint256 left = data.length - i;
            uint256 triple = uint256(uint8(data[i])) * 65536;
            if (left > 1) triple += uint256(uint8(data[i + 1])) * 256;
            if (left > 2) triple += uint256(uint8(data[i + 2]));
            out[o++] = ALPHABET[triple / 262144];
            out[o++] = ALPHABET[(triple / 4096) % 64];
            out[o++] = left > 1 ? ALPHABET[(triple / 64) % 64] : bytes1("=");
            out[o++] = left > 2 ? ALPHABET[triple % 64] : bytes1("=");
        }
    }

    function _same(bytes memory data) internal pure {
        require(keccak256(bytes(ReceiptArt.base64(data))) == keccak256(_reference(data)), "base64 differs");
    }

    function _eq(string memory actual, string memory expected) internal pure {
        require(keccak256(bytes(actual)) == keccak256(bytes(expected)), expected);
    }

    function _pattern(uint256 length, uint256 seed) internal pure returns (bytes memory data) {
        data = new bytes(length);
        for (uint256 i; i < length; ++i) {
            data[i] = bytes1(uint8(uint256(keccak256(abi.encode(seed, length, i)))));
        }
    }

    /// @dev One and two byte tails with every bit set, clear, and mixed: the cases the mask decides.
    function testTailVectors() public pure {
        _eq(ReceiptArt.base64(""), "");
        _eq(ReceiptArt.base64(hex"00"), "AA==");
        _eq(ReceiptArt.base64(hex"ff"), "/w==");
        _eq(ReceiptArt.base64(hex"0000"), "AAA=");
        _eq(ReceiptArt.base64(hex"ffff"), "//8=");
        _eq(ReceiptArt.base64(hex"fbff"), "+/8=");
        _eq(ReceiptArt.base64(hex"ffffff"), "////");
        _eq(ReceiptArt.base64(hex"ffffffff"), "/////w==");
        _eq(ReceiptArt.base64(hex"ffffffffff"), "//////8=");
        _eq(ReceiptArt.base64("f"), "Zg==");
        _eq(ReceiptArt.base64("fo"), "Zm8=");
        _eq(ReceiptArt.base64("foo"), "Zm9v");
        _eq(ReceiptArt.base64("foob"), "Zm9vYg==");
        _eq(ReceiptArt.base64("fooba"), "Zm9vYmE=");
        _eq(ReceiptArt.base64("foobar"), "Zm9vYmFy");
    }

    /// @dev A wrong tail mask lets the bytes before the tail (here the length word, or earlier data
    /// with all bits set) leak into the last group. These would then not match.
    function testTailDoesNotTakeBitsFromTheBytesBeforeIt() public pure {
        // The 31 bytes before a one-byte input are the low bytes of its length word (…01).
        _eq(ReceiptArt.base64(hex"01"), "AQ==");
        // Earlier data is all ones, the tail is zero.
        _eq(ReceiptArt.base64(hex"ffffff00"), "////AA==");
        _eq(ReceiptArt.base64(hex"ffffff0000"), "////AAA=");
        _eq(ReceiptArt.base64(hex"ffffffffffff00"), "////////AA==");
    }

    function testEveryLengthUpTo200MatchesReference() public pure {
        for (uint256 length; length <= 200; ++length) {
            _same(_pattern(length, 1));
            bytes memory ones = new bytes(length);
            for (uint256 i; i < length; ++i) {
                ones[i] = 0xff;
            }
            _same(ones);
        }
    }

    function testFuzzMatchesReference(bytes memory data) public pure {
        _same(data);
    }

    /// @dev The encoder must read nothing past the input: fill the memory after it with ones.
    function testFuzzIgnoresMemoryAfterTheInput(bytes32 seed, uint8 rawLength) public pure {
        uint256 length = uint256(rawLength) % 97;
        bytes memory clean = _pattern(length, uint256(seed));
        bytes memory dirty = new bytes(length + 64);
        for (uint256 i; i < length + 64; ++i) {
            dirty[i] = i < length ? clean[i] : bytes1(0xff);
        }
        // Shorten in place: the 64 bytes after the new end stay set.
        assembly ("memory-safe") {
            mstore(dirty, length)
        }
        require(keccak256(bytes(ReceiptArt.base64(dirty))) == keccak256(_reference(clean)), "read past the end");
    }

    function testFuzzOutputIsCanonical(bytes memory data) public pure {
        bytes memory out = bytes(ReceiptArt.base64(data));
        require(out.length == 4 * ((data.length + 2) / 3), "length");
        uint256 padding = (3 - data.length % 3) % 3;
        for (uint256 i; i < out.length; ++i) {
            bool pad = out[i] == "=";
            require(pad == (i >= out.length - padding), "padding only at the end");
            if (!pad) require(_inAlphabet(out[i]), "alphabet");
        }
    }

    /// @dev A wrong encoding is told apart: the reference is not satisfied by a near miss.
    function testReferenceRejectsNearMisses() public pure {
        require(keccak256(_reference("f")) != keccak256("Zh=="), "tail bits");
        require(keccak256(_reference("fo")) != keccak256("Zm8"), "missing padding");
        require(keccak256(_reference(hex"ffff")) != keccak256("//8A"), "padding as data");
    }

    /// @dev Receipt metadata for wishes whose JSON ends in each of the three tail classes.
    function testTokenUriForEachTailClass() public pure {
        bytes memory prefix = "data:application/json;base64,";
        string[3] memory wishes = ["a", "ab", "abc"];
        bool[3] memory seen;
        for (uint256 i; i < 3; ++i) {
            bytes memory json =
                bytes.concat('{"name":"changeme","description":"', bytes(wishes[i]), '","background_color":"BFE3FF"}');
            seen[json.length % 3] = true;
            bytes memory expected = bytes.concat(prefix, _reference(json));
            require(keccak256(bytes(ReceiptArt.tokenURI(wishes[i]))) == keccak256(expected), "tokenURI");
        }
        require(seen[0] && seen[1] && seen[2], "all tail classes");
    }

    function _inAlphabet(bytes1 c) private pure returns (bool) {
        return (c >= "A" && c <= "Z") || (c >= "a" && c <= "z") || (c >= "0" && c <= "9") || c == "+" || c == "/";
    }
}
