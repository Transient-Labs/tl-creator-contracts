// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import "forge-std-1.14.0/Test.sol";
import {ERC721TL} from "src/erc-721/ERC721TL.sol";
import {ERC7160TL} from "src/erc-721/multi-metadata/ERC7160TL.sol";
import {TRACE} from "src/erc-721/trace/TRACE.sol";
import {ERC1155TL} from "src/erc-1155/ERC1155TL.sol";
import {IERC721TL} from "src/erc-721/IERC721TL.sol";
import {IERC721TLSupply} from "src/erc-721/IERC721TLSupply.sol";
import {IERC721TLRendering} from "src/erc-721/IERC721TLRendering.sol";
import {IERC7160TL} from "src/erc-721/multi-metadata/IERC7160TL.sol";
import {IERC7160} from "src/interfaces/IERC7160.sol";
import {IMutableMetadata} from "src/interfaces/IMutableMetadata.sol";

/// @notice ERC-165 checks for the v4.2.0 per-capability interfaces
contract InterfacesTest is Test {
    ERC721TL erc721;
    ERC7160TL erc7160;
    TRACE trace;
    ERC1155TL erc1155;

    function setUp() public {
        address[] memory admins = new address[](0);
        erc721 = new ERC721TL(false);
        erc721.initialize("a", "b", address(this), 1000, address(this), admins, true, address(0), 0, address(0));
        erc7160 = new ERC7160TL(false);
        erc7160.initialize("a", "b", address(this), 1000, address(this), admins, true, address(0), 0, address(0));
        trace = new TRACE(false);
        trace.initialize("a", "b", address(this), 1000, address(this), admins, address(0));
        erc1155 = new ERC1155TL(false);
        erc1155.initialize("a", "b", address(this), 1000, address(this), admins, true, address(0), 0);
    }

    /// @dev Hardcoded ids match the computed ids and the ids documented in the interfaces
    function test_interfaceIds_hardcoded() public pure {
        assertEq(type(IERC721TL).interfaceId, bytes4(0xd294c531)); // frozen
        assertEq(type(IERC721TLSupply).interfaceId, bytes4(0x62b7a7e8));
        assertEq(type(IERC721TLRendering).interfaceId, bytes4(0xe1eaebb3));
        assertEq(type(IERC7160TL).interfaceId, bytes4(0x33fccb0e));
        assertEq(type(IERC7160).interfaceId, bytes4(0x06e1bc5b));
        assertEq(type(IMutableMetadata).interfaceId, bytes4(0xa5edeaad));
    }

    function test_erc721_interfaces() public view {
        assertTrue(erc721.supportsInterface(0xd294c531)); // IERC721TL (frozen)
        assertTrue(erc721.supportsInterface(type(IERC721TLSupply).interfaceId));
        assertTrue(erc721.supportsInterface(type(IERC721TLRendering).interfaceId));
        assertTrue(erc721.supportsInterface(0xa5edeaad)); // IMutableMetadata
        assertTrue(erc721.supportsInterface(0x2464f17b)); // IStory
        assertTrue(erc721.supportsInterface(0x0d23ecb9)); // IStory (old)
        assertFalse(erc721.supportsInterface(type(IERC7160TL).interfaceId));
        assertFalse(erc721.supportsInterface(type(IERC7160).interfaceId));
    }

    function test_erc7160_interfaces() public view {
        assertTrue(erc7160.supportsInterface(0xd294c531)); // IERC721TL (frozen)
        assertTrue(erc7160.supportsInterface(type(IERC721TLSupply).interfaceId));
        assertTrue(erc7160.supportsInterface(type(IERC7160TL).interfaceId));
        assertTrue(erc7160.supportsInterface(0x06e1bc5b)); // IERC7160
        assertTrue(erc7160.supportsInterface(0x2464f17b)); // IStory
        assertTrue(erc7160.supportsInterface(0x0d23ecb9)); // IStory (old)
        assertFalse(erc7160.supportsInterface(type(IERC721TLRendering).interfaceId));
        assertFalse(erc7160.supportsInterface(0xa5edeaad)); // IMutableMetadata
    }

    function test_trace_interfaces() public view {
        assertTrue(trace.supportsInterface(type(IERC721TLSupply).interfaceId));
        assertTrue(trace.supportsInterface(0xcfec4f64)); // ITRACE
        assertTrue(trace.supportsInterface(0x2464f17b)); // IStory
        assertTrue(trace.supportsInterface(0x0d23ecb9)); // IStory (old)
        assertFalse(trace.supportsInterface(0xd294c531)); // IERC721TL
        assertFalse(trace.supportsInterface(type(IERC721TLRendering).interfaceId));
        assertFalse(trace.supportsInterface(type(IERC7160TL).interfaceId));
    }

    function test_erc1155_interfaces_unchanged() public view {
        assertTrue(erc1155.supportsInterface(0x83b61254)); // IERC1155TL
        assertTrue(erc1155.supportsInterface(0x0d23ecb9)); // IStory (old)
        assertFalse(erc1155.supportsInterface(type(IERC721TLSupply).interfaceId));
        assertFalse(erc1155.supportsInterface(type(IERC721TLRendering).interfaceId));
        assertFalse(erc1155.supportsInterface(type(IERC7160TL).interfaceId));
        assertFalse(erc1155.supportsInterface(0xd294c531)); // IERC721TL
    }

    /// @dev the new interfaces are usable through their own types
    function test_callThroughInterfaces() public {
        erc721.mint(address(this), "uri");
        erc721.burn(1);
        IERC721TLSupply s = IERC721TLSupply(address(erc721));
        assertEq(s.totalSupply(), 0);
        assertEq(s.totalMinted(), 1);
        assertEq(s.totalBurned(), 1);

        IERC721TLRendering r = IERC721TLRendering(address(erc721));
        r.setRenderingContract(address(0x1234));
        assertEq(address(r.renderingContract()), address(0x1234));
        r.lockRenderingContract();
        assertTrue(r.renderingContractLocked());

        erc7160.mint(address(this), "uri");
        IERC7160TL m = IERC7160TL(address(erc7160));
        string[] memory uris = new string[](2);
        uris[0] = "a";
        uris[1] = "b";
        m.addTokenUris(1, uris);
        m.addTokenUris(uris);
        m.addCollectionUri("folder");
        m.updateSharedUri(0, "a2");
        m.updateTokenUri(1, 1, "a3");
        m.setUnpinnedFloatState(true);
        assertEq(m.MAX_TOKEN_URIS(), 1000);
        assertEq(m.MAX_SHARED_URIS(), 1000);
        assertEq(m.getSharedEntryCount(), 3);
        (,,,, string memory sharedUri) = m.getSharedEntry(0);
        assertEq(sharedUri, "a2");
        (bool isShared, uint256 ref) = m.resolveTokenUriIndex(1, 3);
        assertTrue(isShared);
        assertEq(ref, 0);
        (, string[] memory got,) = erc7160.tokenURIs(1);
        assertEq(got.length, 6);
    }
}
