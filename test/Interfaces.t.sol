// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import "forge-std-1.14.0/Test.sol";
import {ERC721TL} from "src/erc-721/ERC721TL.sol";
import {ERC7160TL} from "src/erc-721/multi-metadata/ERC7160TL.sol";
import {TRACE} from "src/erc-721/trace/TRACE.sol";
import {ERC1155TL} from "src/erc-1155/ERC1155TL.sol";
import {IERC721TL} from "src/erc-721/IERC721TL.sol";
import {IERC721TLSupply} from "src/erc-721/IERC721TLSupply.sol";
import {IERC7160TL} from "src/erc-721/multi-metadata/IERC7160TL.sol";
import {ISharedMetadata} from "src/erc-721/multi-metadata/ISharedMetadata.sol";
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
        assertEq(type(IERC7160TL).interfaceId, bytes4(0x137a96a1));
        assertEq(type(ISharedMetadata).interfaceId, bytes4(0x4b1f5561));
        assertEq(type(IERC7160).interfaceId, bytes4(0x06e1bc5b));
        assertEq(type(IMutableMetadata).interfaceId, bytes4(0x34081aa0));
    }

    function test_erc721_interfaces() public view {
        assertTrue(erc721.supportsInterface(0xd294c531)); // IERC721TL (frozen)
        assertTrue(erc721.supportsInterface(type(IERC721TLSupply).interfaceId));
        assertTrue(erc721.supportsInterface(type(IMutableMetadata).interfaceId));
        assertTrue(erc721.supportsInterface(0xa5edeaad)); // IMutableMetadata (old)
        assertTrue(erc721.supportsInterface(0x2464f17b)); // IStory
        assertTrue(erc721.supportsInterface(0x0d23ecb9)); // IStory (old)
        assertFalse(erc721.supportsInterface(type(IERC7160TL).interfaceId));
        assertFalse(erc721.supportsInterface(type(ISharedMetadata).interfaceId));
        assertFalse(erc721.supportsInterface(type(IERC7160).interfaceId));
    }

    function test_erc7160_interfaces() public view {
        assertTrue(erc7160.supportsInterface(0xd294c531)); // IERC721TL (frozen)
        assertTrue(erc7160.supportsInterface(type(IERC721TLSupply).interfaceId));
        assertTrue(erc7160.supportsInterface(type(IERC7160TL).interfaceId));
        assertTrue(erc7160.supportsInterface(type(ISharedMetadata).interfaceId));
        assertTrue(erc7160.supportsInterface(0x06e1bc5b)); // IERC7160
        assertTrue(erc7160.supportsInterface(0x2464f17b)); // IStory
        assertTrue(erc7160.supportsInterface(0x0d23ecb9)); // IStory (old)
        assertFalse(erc7160.supportsInterface(type(IMutableMetadata).interfaceId));
        assertFalse(erc7160.supportsInterface(0xa5edeaad)); // IMutableMetadata (old)
    }

    function test_trace_interfaces() public view {
        assertTrue(trace.supportsInterface(type(IERC721TLSupply).interfaceId));
        assertTrue(trace.supportsInterface(0xcfec4f64)); // ITRACE
        assertTrue(trace.supportsInterface(0x2464f17b)); // IStory
        assertTrue(trace.supportsInterface(0x0d23ecb9)); // IStory (old)
        assertFalse(trace.supportsInterface(0xd294c531)); // IERC721TL
        assertFalse(trace.supportsInterface(type(IMutableMetadata).interfaceId));
        assertFalse(trace.supportsInterface(type(IERC7160TL).interfaceId));
        assertFalse(trace.supportsInterface(type(ISharedMetadata).interfaceId));
    }

    function test_erc1155_interfaces_unchanged() public view {
        assertTrue(erc1155.supportsInterface(0x83b61254)); // IERC1155TL
        assertTrue(erc1155.supportsInterface(0x0d23ecb9)); // IStory (old)
        assertFalse(erc1155.supportsInterface(type(IERC721TLSupply).interfaceId));
        assertFalse(erc1155.supportsInterface(type(IMutableMetadata).interfaceId));
        assertFalse(erc1155.supportsInterface(type(IERC7160TL).interfaceId));
        assertFalse(erc1155.supportsInterface(type(ISharedMetadata).interfaceId));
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

        IMutableMetadata r = IMutableMetadata(address(erc721));
        r.setRenderingContract(address(0x1234));
        assertEq(address(erc721.renderingContract()), address(0x1234));
        r.lockRenderingContract();
        assertTrue(r.renderingContractLocked());

        erc7160.mint(address(this), "uri");
        IERC7160TL m = IERC7160TL(address(erc7160));
        uint256[] memory ids = new uint256[](2);
        ids[0] = 1;
        ids[1] = 1;
        m.addTokenUris(ids, "folder");
        m.updateTokenUri(1, 2, "fixed");
        m.setUnpinnedFloatState(true);
        (uint256 index, string[] memory got,) = erc7160.tokenURIs(1);
        assertEq(index, 2);
        assertEq(got.length, 3);
        assertEq(got[0], "uri");
        assertEq(got[1], "folder/0");
        assertEq(got[2], "fixed");

        ISharedMetadata shared = ISharedMetadata(address(erc7160));
        shared.updateBaseUri(0, "updated");
        assertEq(erc7160.tokenURI(1), "fixed");
        (, got,) = erc7160.tokenURIs(1);
        assertEq(got[1], "updated/0");
        assertEq(got[2], "fixed");
    }
}
