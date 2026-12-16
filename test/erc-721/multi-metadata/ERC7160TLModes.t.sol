// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import "forge-std-1.14.0/Test.sol";
import {Clones} from "@openzeppelin-contracts-5.6.1/proxy/Clones.sol";
import {ERC7160TL} from "src/erc-721/multi-metadata/ERC7160TL.sol";
import {ERC7160TLEditions} from "src/erc-721/multi-metadata/ERC7160TLEditions.sol";
import {ERC7160TLBase} from "src/erc-721/multi-metadata/ERC7160TLBase.sol";

/// @notice Tests for the combined ERC-7160 implementation (#67): mode selection, mode guards, and clones
contract ERC7160TLModesTest is Test {
    ERC7160TLBase perToken;
    ERC7160TLBase editions;

    function _init(ERC7160TLBase c) internal {
        address[] memory admins = new address[](0);
        c.initialize("Test7160", "T7160", address(this), 1000, address(this), admins, true, address(0), 0, address(0));
    }

    function setUp() public {
        address perTokenImpl = address(new ERC7160TL(true));
        address editionsImpl = address(new ERC7160TLEditions(true));
        perToken = ERC7160TLBase(Clones.clone(perTokenImpl));
        editions = ERC7160TLBase(Clones.clone(editionsImpl));
        _init(perToken);
        _init(editions);
    }

    function test_modeComesFromImplementation() public view {
        assertFalse(perToken.isEditions());
        assertTrue(editions.isEditions());
        assertEq(perToken.VERSION(), "4.2.0");
        assertEq(editions.VERSION(), "4.2.0");
    }

    function test_implementationsAreDisabled() public {
        ERC7160TL impl = new ERC7160TL(true);
        address[] memory admins = new address[](0);
        vm.expectRevert();
        impl.initialize("a", "b", address(this), 0, address(this), admins, true, address(0), 0, address(0));
    }

    function test_perToken_rejectsEditionsAddTokenUris() public {
        perToken.mint(address(this), "uri");
        string[] memory uris = new string[](1);
        uris[0] = "shared";
        vm.expectRevert(ERC7160TLBase.MetadataModeMismatch.selector);
        perToken.addTokenUris(uris);
    }

    function test_editions_rejectsPerTokenAddTokenUris() public {
        string[] memory uris = new string[](1);
        uris[0] = "shared";
        editions.addTokenUris(uris);
        editions.mint(address(this), "ignored");
        uint256[] memory ids = new uint256[](1);
        ids[0] = 1;
        vm.expectRevert(ERC7160TLBase.MetadataModeMismatch.selector);
        editions.addTokenUris(ids, "base");
    }

    function test_modeGuard_stillChecksAccessFirst(address user) public {
        vm.assume(user != address(this));
        string[] memory uris = new string[](1);
        uris[0] = "shared";
        vm.prank(user);
        vm.expectRevert(ERC7160TLBase.NotOwnerAdminOrMintContract.selector);
        perToken.addTokenUris(uris);
    }

    function test_editions_ignoresMintUris_allMintPaths() public {
        string[] memory uris = new string[](2);
        uris[0] = "shared0";
        uris[1] = "shared1";
        editions.addTokenUris(uris);

        address[] memory recipients = new address[](2);
        recipients[0] = address(1);
        recipients[1] = address(2);
        editions.mint(address(this), "");
        editions.mint(address(this), "x", address(3), 100);
        editions.batchMint(address(4), 3, "");
        editions.airdrop(recipients, "");

        for (uint256 id = 1; id <= 7; id++) {
            assertEq(editions.tokenURI(id), "shared0");
            (uint256 index, string[] memory got, bool pinned) = editions.tokenURIs(id);
            assertEq(index, 0);
            assertEq(got.length, 2);
            assertFalse(pinned);
        }
        assertEq(editions.ownerOf(4), address(4));
        assertEq(editions.ownerOf(5), address(4));
        assertEq(editions.ownerOf(6), address(1));
        assertEq(editions.ownerOf(7), address(2));
    }

    function test_perToken_requiresMintUris() public {
        vm.expectRevert(ERC7160TLBase.EmptyTokenURI.selector);
        perToken.mint(address(this), "");
    }

    function test_editions_requiresSharedUrisBeforeMint() public {
        vm.expectRevert(ERC7160TLBase.EmptyTokenURIs.selector);
        editions.mint(address(this), "uri");
    }

    /// @notice #69 - totalMinted / totalBurned in both modes
    function test_totalMinted_totalBurned_bothModes() public {
        string[] memory shared = new string[](1);
        shared[0] = "shared";
        editions.addTokenUris(shared);
        ERC7160TLBase[2] memory cs = [perToken, editions];
        for (uint256 i = 0; i < 2; i++) {
            ERC7160TLBase c = cs[i];
            c.mint(address(this), "uri");
            c.batchMint(address(this), 2, "batch");
            c.burn(3);
            assertEq(c.totalMinted(), 3);
            assertEq(c.totalBurned(), 1);
            assertEq(c.totalSupply(), 2);
        }
    }

    /// @notice #70 - batch lookups in per-token mode
    function test_batchLookup_perToken() public {
        for (uint256 b = 0; b < 20; b++) {
            perToken.batchMint(address(uint160(100 + b)), 3, "batch");
            perToken.mint(address(this), "single");
        }
        for (uint256 b = 0; b < 20; b++) {
            uint256 first = b * 4 + 1;
            for (uint256 k = 0; k < 3; k++) {
                assertEq(perToken.ownerOf(first + k), address(uint160(100 + b)));
                assertEq(perToken.tokenURI(first + k), string(abi.encodePacked("batch/", vm.toString(k))));
            }
            assertEq(perToken.tokenURI(first + 3), "single");
        }
    }
}
