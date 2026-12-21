// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import "forge-std-1.14.0/Test.sol";
import {Strings} from "@openzeppelin-contracts-5.6.1/utils/Strings.sol";
import {Clones} from "@openzeppelin-contracts-5.6.1/proxy/Clones.sol";
import {ERC7160TL} from "src/erc-721/multi-metadata/ERC7160TL.sol";
import {OwnableAccessControlUpgradeable} from "src/lib/OwnableAccessControlUpgradeable.sol";

/// @notice Tests for the v4.2.0 ERC-7160 metadata model: own entries + shared log (ALL / RANGE, appendId),
///         chronological merge, stable pins, updates (#66), caps, and editions-style usage (#67)
contract ERC7160TLSharedTest is Test {
    using Strings for uint256;

    ERC7160TL c;

    event MetadataUpdate(uint256 tokenId);
    event BatchMetadataUpdate(uint256 fromTokenId, uint256 toTokenId);
    event SharedUriAdded(uint256 indexed entryId, uint8 scope, bool appendId);
    event TokenUriPinned(uint256 indexed tokenId, uint256 indexed index);

    function setUp() public {
        c = new ERC7160TL(false);
        address[] memory admins = new address[](0);
        c.initialize("Test7160", "T7160", address(this), 1000, address(this), admins, true, address(0), 0, address(0));
    }

    /////////////////////////////////////////////////////////////////////
    // helpers
    /////////////////////////////////////////////////////////////////////

    function _ids(uint256 a) internal pure returns (uint256[] memory ids) {
        ids = new uint256[](1);
        ids[0] = a;
    }

    function _ids(uint256 a, uint256 b) internal pure returns (uint256[] memory ids) {
        ids = new uint256[](2);
        ids[0] = a;
        ids[1] = b;
    }

    function _ids(uint256 a, uint256 b, uint256 d) internal pure returns (uint256[] memory ids) {
        ids = new uint256[](3);
        ids[0] = a;
        ids[1] = b;
        ids[2] = d;
    }

    function _strs(string memory a) internal pure returns (string[] memory s) {
        s = new string[](1);
        s[0] = a;
    }

    function _strs(string memory a, string memory b) internal pure returns (string[] memory s) {
        s = new string[](2);
        s[0] = a;
        s[1] = b;
    }

    function _folder(string memory base, uint256 tokenId) internal pure returns (string memory) {
        return string(abi.encodePacked(base, "/", tokenId.toString()));
    }

    function _uris(uint256 tokenId) internal view returns (string[] memory uris) {
        (, uris,) = c.tokenURIs(tokenId);
    }

    function _assertUris(uint256 tokenId, string[] memory expected) internal view {
        string[] memory got = _uris(tokenId);
        assertEq(got.length, expected.length, "length");
        for (uint256 i = 0; i < got.length; i++) {
            assertEq(got[i], expected[i]);
        }
    }

    /////////////////////////////////////////////////////////////////////
    // deployment
    /////////////////////////////////////////////////////////////////////

    function test_clone_and_disabledImplementation() public {
        address impl = address(new ERC7160TL(true));
        address[] memory admins = new address[](0);
        vm.expectRevert();
        ERC7160TL(impl).initialize("a", "b", address(this), 0, address(this), admins, true, address(0), 0, address(0));

        ERC7160TL clone = ERC7160TL(Clones.clone(impl));
        clone.initialize("a", "b", address(this), 0, address(this), admins, true, address(0), 0, address(0));
        clone.mint(address(this), "m");
        clone.addTokenUris(_strs("shared"));
        assertEq(clone.VERSION(), "4.2.0");
        assertEq(clone.MAX_TOKEN_URIS(), 1000);
        assertEq(clone.MAX_SHARED_URIS(), 1000);
        (, string[] memory uris,) = clone.tokenURIs(1);
        assertEq(uris.length, 2);
        assertEq(uris[1], "shared");
    }

    /////////////////////////////////////////////////////////////////////
    // editions-style usage (addTokenUris(string[]) -> ALL entries)
    /////////////////////////////////////////////////////////////////////

    function test_editions_sharedUris_afterMint() public {
        // shared uris can't be added before anything is minted: they would cover no tokens
        vm.expectRevert(ERC7160TL.NoTokensMinted.selector);
        c.addTokenUris(_strs("e0", "e1"));

        c.mint(address(this), "e0");
        c.batchMint(address(this), 2, "batch");
        address[] memory recipients = new address[](2);
        recipients[0] = address(1);
        recipients[1] = address(2);
        c.airdrop(recipients, "air");
        c.setApprovedMintContracts(recipients, true);
        vm.prank(address(1));
        c.externalMint(address(this), "ext");

        vm.expectEmit(true, true, true, true);
        emit BatchMetadataUpdate(1, 6);
        c.addTokenUris(_strs("e2"));

        string[6] memory mints = ["e0", "batch/0", "batch/1", "air/0", "air/1", "ext"];
        for (uint256 id = 1; id <= 6; id++) {
            string[] memory expected = new string[](2);
            expected[0] = mints[id - 1];
            expected[1] = "e2";
            _assertUris(id, expected);
            assertEq(c.tokenURI(id), mints[id - 1]);
        }

        // float -> latest shared uri for tokens that existed when it was added
        c.setUnpinnedFloatState(true);
        c.mint(address(this), "late");
        for (uint256 id = 1; id <= 6; id++) {
            assertEq(c.tokenURI(id), "e2");
            (uint256 index,,) = c.tokenURIs(id);
            assertEq(index, 1);
        }
        // token 7 was minted after e2, so it only has its mint uri
        assertEq(c.tokenURI(7), "late");
        (uint256 lateIndex,,) = c.tokenURIs(7);
        assertEq(lateIndex, 0);
        string[] memory lateExpected = new string[](1);
        lateExpected[0] = "late";
        _assertUris(7, lateExpected);

        // pin the mint uri
        c.pinTokenURI(7, 0);
        assertEq(c.tokenURI(7), "late");
        c.addTokenUris(_strs("e3"));
        assertEq(c.tokenURI(7), "late");
        // once unpinned, token 7 floats to e3, which was added after it was minted
        c.unpinTokenURI(7);
        assertEq(c.tokenURI(7), "e3");
        assertEq(c.tokenURI(6), "e3");
    }

    function test_addTokenUrisShared_errors() public {
        vm.expectRevert(ERC7160TL.EmptyTokenURIs.selector);
        c.addTokenUris(new string[](0));
        vm.expectRevert(ERC7160TL.EmptyTokenURI.selector);
        c.addTokenUris(_strs("ok", ""));
        vm.expectRevert(ERC7160TL.EmptyTokenURI.selector);
        c.addCollectionUri("");
    }

    function test_writers_accessControl(address user) public {
        vm.assume(user != address(this) && user != address(0));
        c.mint(address(this), "m");
        address[] memory users = new address[](1);
        users[0] = user;

        vm.startPrank(user);
        vm.expectRevert(ERC7160TL.NotOwnerAdminOrMintContract.selector);
        c.addTokenUris(_strs("x"));
        vm.expectRevert(ERC7160TL.NotOwnerAdminOrMintContract.selector);
        c.addCollectionUri("x");
        vm.expectRevert(ERC7160TL.NotOwnerAdminOrMintContract.selector);
        c.addTokenUris(1, _strs("x"));
        vm.stopPrank();

        // approved mint contract + admin can add
        c.setApprovedMintContracts(users, true);
        vm.startPrank(user);
        c.addTokenUris(_strs("x"));
        c.addCollectionUri("x");
        c.addTokenUris(1, _strs("x"));
        vm.stopPrank();
        c.setApprovedMintContracts(users, false);
        c.setRole(c.ADMIN_ROLE(), users, true);
        vm.startPrank(user);
        c.addTokenUris(_strs("y"));
        c.addCollectionUri("y");
        c.addTokenUris(1, _strs("y"));
        vm.stopPrank();
        assertEq(_uris(1).length, 7);
    }

    /////////////////////////////////////////////////////////////////////
    // appendId (folder) entries
    /////////////////////////////////////////////////////////////////////

    function test_addCollectionUri_appendsTokenId() public {
        c.mint(address(this), "m1");
        c.batchMint(address(this), 3, "b"); // 2-4
        vm.expectEmit(true, true, true, true);
        emit SharedUriAdded(0, 0, true);
        vm.expectEmit(true, true, true, true);
        emit BatchMetadataUpdate(1, 4);
        c.addCollectionUri("ar://folder");
        c.mint(address(this), "m5"); // minted after the folder entry, so not covered
        for (uint256 id = 1; id <= 4; id++) {
            assertEq(_uris(id)[1], _folder("ar://folder", id));
        }
        assertEq(_uris(5).length, 1);
        c.setUnpinnedFloatState(true);
        assertEq(c.tokenURI(4), "ar://folder/4");
        assertEq(c.tokenURI(5), "m5");
    }

    /////////////////////////////////////////////////////////////////////
    // RANGE / non-consecutive coverage
    /////////////////////////////////////////////////////////////////////

    function test_nonConsecutive_ownEntryPerPosition() public {
        c.batchMint(address(this), 600, "b");
        uint256[] memory ids = _ids(513, 1, 300);
        vm.recordLogs();
        c.addTokenUris(ids, "set");
        Vm.Log[] memory logs = vm.getRecordedLogs();
        uint256 updates = 0;
        for (uint256 i = 0; i < logs.length; i++) {
            assertTrue(logs[i].topics[0] != SharedUriAdded.selector);
            if (logs[i].topics[0] == MetadataUpdate.selector) updates++;
        }
        assertEq(updates, 3);
        assertEq(_uris(513)[1], "set/0");
        assertEq(_uris(1)[1], "set/1");
        assertEq(_uris(300)[1], "set/2");
        assertEq(_uris(2).length, 1);
        assertEq(_uris(256).length, 1);
        assertEq(_uris(512).length, 1);
        assertEq(_uris(514).length, 1);
    }

    function test_duplicateIds_ownEntryPerPosition() public {
        c.batchMint(address(this), 5, "b");
        c.addTokenUris(_ids(3, 3, 5), "set");
        string[] memory u = _uris(3);
        assertEq(u.length, 3);
        assertEq(u[1], "set/0");
        assertEq(u[2], "set/1");
        assertEq(_uris(5)[1], "set/2");
        assertEq(_uris(4).length, 1);
    }

    function test_range_coverage_and_event() public {
        c.batchMint(address(this), 10, "b");
        uint256[] memory ids = new uint256[](4);
        for (uint256 i = 0; i < 4; i++) {
            ids[i] = 4 + i; // 4..7
        }
        vm.expectEmit(true, true, true, true);
        emit SharedUriAdded(0, 1, false);
        vm.expectEmit(true, true, true, true);
        emit BatchMetadataUpdate(4, 7);
        c.addTokenUris(ids, "range");
        for (uint256 id = 1; id <= 10; id++) {
            string[] memory u = _uris(id);
            if (id >= 4 && id <= 7) {
                assertEq(u.length, 2);
                assertEq(u[1], _folder("range", id - 4));
            } else {
                assertEq(u.length, 1);
            }
        }
    }

    function test_multiId_errors() public {
        c.mint(address(this), "m");
        vm.expectRevert(ERC7160TL.TokenDoesntExist.selector);
        c.addTokenUris(_ids(1, 2), "x");
        vm.expectRevert(ERC7160TL.NoTokensSpecified.selector);
        c.addTokenUris(new uint256[](0), "x");
        vm.expectRevert(ERC7160TL.EmptyTokenURI.selector);
        c.addTokenUris(1, _strs(""));
    }

    /////////////////////////////////////////////////////////////////////
    // chronological merge + stable pins
    /////////////////////////////////////////////////////////////////////

    function test_mixedOrdering_explicit() public {
        c.mint(address(this), "m1"); // 1
        c.mint(address(this), "m2"); // 2
        c.addTokenUris(1, _strs("own1a")); //            token 1: own
        c.addTokenUris(_strs("all0")); //               shared 0: ALL
        c.addTokenUris(2, _strs("own2a")); //            token 2: own
        c.addTokenUris(_ids(1, 2), "range"); //         shared 1: RANGE 1-2 (folder index)
        c.addTokenUris(1, _strs("own1b")); //            token 1: own
        c.addCollectionUri("col"); //                   shared 2: ALL folder

        string[] memory e1 = new string[](6);
        e1[0] = "m1";
        e1[1] = "own1a";
        e1[2] = "all0";
        e1[3] = "range/0";
        e1[4] = "own1b";
        e1[5] = "col/1";
        _assertUris(1, e1);

        string[] memory e2 = new string[](5);
        e2[0] = "m2";
        e2[1] = "all0";
        e2[2] = "own2a";
        e2[3] = "range/1";
        e2[4] = "col/2";
        _assertUris(2, e2);

        // pin token 1 to a shared entry (index 3) and token 2 to an own entry (index 2)
        vm.expectEmit(true, true, true, true);
        emit TokenUriPinned(1, 3);
        c.pinTokenURI(1, 3);
        c.pinTokenURI(2, 2);

        // more appends of every kind
        c.addTokenUris(2, _strs("own2b"));
        c.addTokenUris(_strs("all1"));
        c.addTokenUris(1, _strs("own1c"));

        (uint256 index, string[] memory u, bool pinned) = c.tokenURIs(1);
        assertTrue(pinned);
        assertEq(index, 3);
        assertEq(u[3], "range/0");
        assertEq(u.length, 8);
        assertEq(u[6], "all1");
        assertEq(u[7], "own1c");
        assertEq(c.tokenURI(1), "range/0");

        (index, u, pinned) = c.tokenURIs(2);
        assertEq(index, 2);
        assertEq(u[2], "own2a");
        assertEq(u[5], "own2b");
        assertEq(u[6], "all1");
        assertEq(c.tokenURI(2), "own2a");

        // unpin + float -> latest; float picks shared if it is newer than the last own entry
        c.unpinTokenURI(1);
        c.unpinTokenURI(2);
        c.setUnpinnedFloatState(true);
        assertEq(c.tokenURI(1), "own1c");
        assertEq(c.tokenURI(2), "all1");
        (index,,) = c.tokenURIs(2);
        assertEq(index, 6);

        // pin index 0 (mint uri)
        c.pinTokenURI(2, 0);
        assertEq(c.tokenURI(2), "m2");
        (index,,) = c.tokenURIs(2);
        assertEq(index, 0);
    }

    function test_pin_invalidIndex() public {
        c.mint(address(this), "m1");
        c.mint(address(this), "m2");
        c.addTokenUris(2, _strs("own2"));
        c.addTokenUris(_ids(1, 2, 2), "set"); // own entries: 1 -> set/0, 2 -> set/1 and set/2
        c.addTokenUris(_ids(2, 2), "set2"); // own entries: 2 -> set2/0 and set2/1
        assertEq(_uris(1).length, 2);
        c.pinTokenURI(1, 1);
        vm.expectRevert(ERC7160TL.InvalidTokenURIIndex.selector);
        c.pinTokenURI(1, 2);
        c.pinTokenURI(2, 3);
        assertEq(c.tokenURI(2), "set/2"); // index 3
        vm.expectRevert(ERC7160TL.InvalidTokenURIIndex.selector);
        c.pinTokenURI(2, 6); // token 2 has indices 0..5
    }

    /// @dev Random sequence of own / non-consecutive / RANGE / ALL / ALL-folder appends checked against a simple model:
    ///      each append adds to the end of every covered token's list, so the model is just append-in-order
    function test_fuzz_mixedOrdering_matchesModel(uint256 seed, uint8 numOps) public {
        numOps = uint8(bound(numOps, 1, 40));
        c.mint(address(this), "m1"); // 1
        c.batchMint(address(this), 3, "b"); // 2, 3, 4
        c.mint(address(this), "m5"); // 5

        string[][] memory model = new string[][](6);
        uint256[] memory counts = new uint256[](6);
        for (uint256 t = 1; t <= 5; t++) {
            model[t] = new string[](numOps + 1);
            counts[t] = 1;
        }
        model[1][0] = "m1";
        model[2][0] = "b/0";
        model[3][0] = "b/1";
        model[4][0] = "b/2";
        model[5][0] = "m5";

        uint256 pinnedToken;
        uint256 pinnedIndex;
        string memory pinnedUri;

        for (uint256 op = 0; op < numOps; op++) {
            uint256 r = uint256(keccak256(abi.encode(seed, op)));
            string memory u = string(abi.encodePacked("u", op.toString()));
            uint256 kind = r % 5;
            if (kind == 0) {
                uint256 t = 1 + ((r >> 8) % 5);
                c.addTokenUris(_ids(t), u);
                model[t][counts[t]++] = string(abi.encodePacked(u, "/0"));
            } else if (kind == 1 || kind == 2) {
                // consecutive ascending ids -> RANGE (folder index); otherwise one own entry per position
                uint256 n;
                uint256[] memory tmp = new uint256[](5);
                if (kind == 1) {
                    for (uint256 t = 1; t <= 5; t++) {
                        if ((r >> (16 + t)) & 1 == 1) tmp[n++] = t;
                    }
                } else {
                    uint256 from = 1 + ((r >> 8) % 4);
                    uint256 to = from + 1 + ((r >> 16) % (5 - from));
                    for (uint256 t = from; t <= to; t++) {
                        tmp[n++] = t;
                    }
                }
                if (n < 2) continue;
                uint256[] memory ids = new uint256[](n);
                for (uint256 i = 0; i < n; i++) {
                    ids[i] = tmp[i];
                    model[tmp[i]][counts[tmp[i]]++] = _folder(u, i); // folder index
                }
                c.addTokenUris(ids, u);
            } else if (kind == 3) {
                c.addTokenUris(_strs(u));
                for (uint256 t = 1; t <= 5; t++) {
                    model[t][counts[t]++] = u;
                }
            } else {
                c.addCollectionUri(u);
                for (uint256 t = 1; t <= 5; t++) {
                    model[t][counts[t]++] = _folder(u, t);
                }
            }

            // pin something halfway through and keep checking it never moves
            if (op == numOps / 2 && pinnedToken == 0) {
                pinnedToken = 1 + ((r >> 40) % 5);
                pinnedIndex = (r >> 48) % counts[pinnedToken];
                pinnedUri = model[pinnedToken][pinnedIndex];
                c.pinTokenURI(pinnedToken, pinnedIndex);
            }
        }

        c.setUnpinnedFloatState(true);
        for (uint256 t = 1; t <= 5; t++) {
            (uint256 index, string[] memory got, bool pinned) = c.tokenURIs(t);
            assertEq(got.length, counts[t]);
            for (uint256 i = 0; i < counts[t]; i++) {
                assertEq(got[i], model[t][i]);
            }
            if (t == pinnedToken) {
                assertTrue(pinned);
                assertEq(index, pinnedIndex);
                assertEq(c.tokenURI(t), pinnedUri);
            } else {
                assertFalse(pinned);
                assertEq(index, counts[t] - 1);
                assertEq(c.tokenURI(t), model[t][counts[t] - 1]);
            }
        }
    }

    /////////////////////////////////////////////////////////////////////
    // updates (#66)
    /////////////////////////////////////////////////////////////////////

    function _setupForUpdates() internal {
        c.mint(address(this), "m1"); // 1
        c.batchMint(address(this), 2, "b"); // 2, 3
        c.addTokenUris(1, _strs("own1")); //        1: [m1, own1]
        c.addTokenUris(_strs("all0")); //          all: + all0
        c.addTokenUris(1, _strs("own1b")); //       1: + own1b
        c.addTokenUris(_ids(2, 3), "range"); //    2,3: + range/(x - 2)
        c.addTokenUris(_ids(1, 3), "set"); //      1,3: own entries set/0, set/1
    }

    function test_updateTokenUri_ownEntries() public {
        _setupForUpdates();
        c.pinTokenURI(1, 3); // own1b
        vm.expectEmit(true, true, true, true);
        emit MetadataUpdate(1);
        c.updateTokenUri(1, 3, "own1b-fixed");
        assertEq(c.tokenURI(1), "own1b-fixed");
        (uint256 index, string[] memory u,) = c.tokenURIs(1);
        assertEq(index, 3);
        assertEq(u[1], "own1");
        assertEq(u[3], "own1b-fixed");

        // index 0 keeps its current behavior (mint uri, incl. batch minted tokens)
        c.updateTokenUri(1, 0, "m1-fixed");
        c.updateTokenUri(2, 0, "b0-fixed");
        assertEq(_uris(1)[0], "m1-fixed");
        assertEq(_uris(2)[0], "b0-fixed");
        assertEq(_uris(3)[0], "b/1");
    }

    function test_updateTokenUri_errors() public {
        _setupForUpdates();
        vm.expectRevert(ERC7160TL.CannotUpdateSharedURI.selector);
        c.updateTokenUri(1, 2, "x"); // all0
        // (1, 3) is not consecutive, so "set" is an own entry of token 1 and can be updated
        c.updateTokenUri(1, 4, "set-fixed");
        assertEq(_uris(1)[4], "set-fixed");
        vm.expectRevert(ERC7160TL.CannotUpdateSharedURI.selector);
        c.updateTokenUri(2, 2, "x"); // range/2
        vm.expectRevert(ERC7160TL.InvalidTokenURIIndex.selector);
        c.updateTokenUri(1, 5, "x");
        vm.expectRevert(ERC7160TL.InvalidTokenURIIndex.selector);
        c.updateTokenUri(2, 3, "x");
        vm.expectRevert(ERC7160TL.TokenDoesntExist.selector);
        c.updateTokenUri(4, 0, "x");
        vm.expectRevert(ERC7160TL.EmptyTokenURI.selector);
        c.updateTokenUri(1, 1, "");
    }

    function test_updateSharedUri_eventsAndScope() public {
        _setupForUpdates();
        c.pinTokenURI(3, 3); // set/1 (own entry)
        // ALL -> whole collection
        vm.expectEmit(true, true, true, true);
        emit BatchMetadataUpdate(1, 3);
        c.updateSharedUri(0, "all0-fixed");
        // RANGE -> its range
        vm.expectEmit(true, true, true, true);
        emit BatchMetadataUpdate(2, 3);
        c.updateSharedUri(1, "range-fixed");
        // only two shared entries exist (the non-consecutive (1, 3) call wrote own entries)
        vm.expectRevert(ERC7160TL.SharedURIDoesntExist.selector);
        c.updateSharedUri(2, "set-fixed");

        assertEq(_uris(1)[2], "all0-fixed");
        assertEq(_uris(2)[2], "range-fixed/0");
        assertEq(_uris(3)[2], "range-fixed/1");
        assertEq(c.tokenURI(3), "set/1");
        assertEq(_uris(1)[4], "set/0");
        assertEq(_uris(2).length, 3); // coverage unchanged

        vm.expectRevert(ERC7160TL.SharedURIDoesntExist.selector);
        c.updateSharedUri(3, "x");
        vm.expectRevert(ERC7160TL.EmptyTokenURI.selector);
        c.updateSharedUri(0, "");
    }

    function test_updates_accessControl(address user) public {
        vm.assume(user != address(this) && user != address(0));
        _setupForUpdates();
        address[] memory users = new address[](1);
        users[0] = user;
        bytes memory err =
            abi.encodeWithSelector(OwnableAccessControlUpgradeable.NotRoleOrOwner.selector, c.ADMIN_ROLE());

        vm.prank(user);
        vm.expectRevert(err);
        c.updateTokenUri(1, 1, "x");
        vm.prank(user);
        vm.expectRevert(err);
        c.updateSharedUri(0, "x");

        // approved mint contracts can add but not update
        c.setApprovedMintContracts(users, true);
        vm.prank(user);
        vm.expectRevert(err);
        c.updateTokenUri(1, 1, "x");
        vm.prank(user);
        vm.expectRevert(err);
        c.updateSharedUri(0, "x");
        c.setApprovedMintContracts(users, false);

        // token owner can't update
        c.transferFrom(address(this), user, 1);
        vm.prank(user);
        vm.expectRevert(err);
        c.updateTokenUri(1, 1, "x");

        // admin can
        c.setRole(c.ADMIN_ROLE(), users, true);
        vm.startPrank(user);
        c.updateTokenUri(1, 1, "admin");
        c.updateSharedUri(0, "admin-all");
        vm.stopPrank();
        assertEq(_uris(1)[1], "admin");
        assertEq(_uris(1)[2], "admin-all");
    }

    /////////////////////////////////////////////////////////////////////
    // caps
    /////////////////////////////////////////////////////////////////////

    function test_cap_tokenUris() public {
        c.mint(address(this), "m");
        c.mint(address(this), "m2");
        uint256 max = c.MAX_TOKEN_URIS();
        for (uint256 i = 0; i < max; i++) {
            c.addTokenUris(1, _strs("x"));
        }
        assertEq(_uris(1).length, max + 1);
        vm.expectRevert(ERC7160TL.TooManyTokenURIs.selector);
        c.addTokenUris(1, _strs("x"));
        // other tokens and shared entries are unaffected
        c.addTokenUris(2, _strs("y"));
        c.addTokenUris(_strs("all"));
        assertEq(_uris(1).length, max + 2);
        c.pinTokenURI(1, max);
        assertEq(c.tokenURI(1), "x");
        c.setUnpinnedFloatState(true);
        c.unpinTokenURI(1);
        assertEq(c.tokenURI(1), "all");
    }

    function test_cap_sharedUris() public {
        c.mint(address(this), "m");
        c.mint(address(this), "m2");
        uint256 max = c.MAX_SHARED_URIS();
        string[] memory batch = new string[](100);
        for (uint256 i = 0; i < 100; i++) {
            batch[i] = "s";
        }
        for (uint256 i = 0; i < max / 100; i++) {
            c.addTokenUris(batch);
        }
        assertEq(_uris(1).length, max + 1);
        vm.expectRevert(ERC7160TL.TooManySharedURIs.selector);
        c.addTokenUris(_strs("x"));
        vm.expectRevert(ERC7160TL.TooManySharedURIs.selector);
        c.addCollectionUri("x");
        // consecutive-id addTokenUris falls back to own entries when shared log is full
        c.addTokenUris(_ids(1, 2), "x");
        assertEq(_uris(1).length, max + 2);
        assertEq(_uris(2).length, max + 2);
        assertEq(_uris(1)[max + 1], "x/0");
        assertEq(_uris(2)[max + 1], "x/1");
        // own entries still work
        c.addTokenUris(1, _strs("own"));
        c.setUnpinnedFloatState(true);
        assertEq(c.tokenURI(1), "own");
        assertEq(c.tokenURI(2), "x/1");
    }

    function test_cap_sharedUris_batchRevertsAtomically() public {
        c.mint(address(this), "m");
        uint256 max = c.MAX_SHARED_URIS();
        string[] memory batch = new string[](max + 1);
        for (uint256 i = 0; i < max + 1; i++) {
            batch[i] = "s";
        }
        vm.expectRevert(ERC7160TL.TooManySharedURIs.selector);
        c.addTokenUris(batch);
    }

    /////////////////////////////////////////////////////////////////////
    // ported from v4.2.0-mode tests: counters + batch lookup
    /////////////////////////////////////////////////////////////////////

    function test_totalMinted_totalBurned() public {
        c.mint(address(this), "uri");
        c.batchMint(address(this), 2, "batch");
        c.burn(3);
        assertEq(c.totalMinted(), 3);
        assertEq(c.totalBurned(), 1);
        assertEq(c.totalSupply(), 2);
    }

    function test_batchLookup() public {
        for (uint256 b = 0; b < 20; b++) {
            c.batchMint(address(uint160(100 + b)), 3, "batch");
            c.mint(address(this), "single");
        }
        for (uint256 b = 0; b < 20; b++) {
            uint256 first = b * 4 + 1;
            for (uint256 k = 0; k < 3; k++) {
                assertEq(c.ownerOf(first + k), address(uint160(100 + b)));
                assertEq(c.tokenURI(first + k), string(abi.encodePacked("batch/", k.toString())));
            }
            assertEq(c.tokenURI(first + 3), "single");
        }
    }

    /////////////////////////////////////////////////////////////////////
    // addTokenUris(uint256 tokenId, string[] uris)
    /////////////////////////////////////////////////////////////////////

    function _five() internal pure returns (string[] memory u) {
        u = new string[](5);
        for (uint256 i = 0; i < 5; i++) {
            u[i] = string(abi.encodePacked("batch", vm.toString(i)));
        }
    }

    function test_batchOwn_appendsInOrder_asIs_singleEvent() public {
        c.mint(address(this), "m1");
        c.mint(address(this), "m2");
        vm.recordLogs();
        c.addTokenUris(1, _five());
        Vm.Log[] memory logs = vm.getRecordedLogs();
        uint256 updates = 0;
        for (uint256 i = 0; i < logs.length; i++) {
            if (logs[i].topics[0] == MetadataUpdate.selector) updates++;
        }
        assertEq(updates, 1);
        vm.expectEmit(true, true, true, true);
        emit MetadataUpdate(1);
        c.addTokenUris(1, _strs("again"));

        string[] memory u = _uris(1);
        assertEq(u.length, 7);
        assertEq(u[1], "batch0");
        assertEq(u[5], "batch4");
        assertEq(u[6], "again");
        assertEq(_uris(2).length, 1);
    }

    function test_batchOwn_mixedWithShared_orderAndPinStability() public {
        c.mint(address(this), "m1");
        c.mint(address(this), "m2");
        c.addTokenUris(_strs("all0")); //          shared 0
        c.addTokenUris(1, _five()); //             own 0..4, recorded len 1
        c.addTokenUris(_ids(1, 2), "range"); //    shared 1 (folder)
        c.addTokenUris(1, _strs("own5", "own6")); // own 5,6 recorded len 2
        c.addCollectionUri("col"); //              shared 2

        string[] memory e = new string[](11);
        e[0] = "m1";
        e[1] = "all0";
        e[2] = "batch0";
        e[3] = "batch1";
        e[4] = "batch2";
        e[5] = "batch3";
        e[6] = "batch4";
        e[7] = "range/0";
        e[8] = "own5";
        e[9] = "own6";
        e[10] = "col/1";
        _assertUris(1, e);
        assertEq(_uris(2).length, 4);

        // pin a batch-own entry and a later own entry
        c.pinTokenURI(1, 4);
        assertEq(c.tokenURI(1), "batch2");
        c.pinTokenURI(2, 2); // range/1

        // later appends of every kind
        c.addTokenUris(1, _five());
        c.addTokenUris(_strs("all1"));
        c.addTokenUris(1, _strs("ownLater"));

        (uint256 index, string[] memory u, bool pinned) = c.tokenURIs(1);
        assertTrue(pinned);
        assertEq(index, 4);
        assertEq(u[4], "batch2");
        assertEq(u.length, 18);
        assertEq(u[11], "batch0");
        assertEq(u[15], "batch4");
        assertEq(u[16], "all1");
        assertEq(u[17], "ownLater");
        assertEq(c.tokenURI(1), "batch2");
        assertEq(c.tokenURI(2), "range/1");

        // update one of the batch's own entries in place
        c.updateTokenUri(1, 5, "batch3-fixed");
        assertEq(_uris(1)[5], "batch3-fixed");
        assertEq(c.tokenURI(1), "batch2");

        // float -> latest own entry
        c.unpinTokenURI(1);
        c.setUnpinnedFloatState(true);
        assertEq(c.tokenURI(1), "ownLater");
    }

    function test_batchOwn_capBoundary() public {
        c.mint(address(this), "m");
        uint256 max = c.MAX_TOKEN_URIS();
        string[] memory many = new string[](max - 1);
        for (uint256 i = 0; i < max - 1; i++) {
            many[i] = "x";
        }
        c.addTokenUris(1, many); // max - 1 own entries
        // 2 more would exceed the cap
        vm.expectRevert(ERC7160TL.TooManyTokenURIs.selector);
        c.addTokenUris(1, _strs("a", "b"));
        assertEq(_uris(1).length, max); // atomic: nothing added
        // exactly reaching the cap is fine
        c.addTokenUris(1, _strs("a"));
        assertEq(_uris(1).length, max + 1);
        vm.expectRevert(ERC7160TL.TooManyTokenURIs.selector);
        c.addTokenUris(1, _strs("b"));
        // single-id path hits the same cap
        vm.expectRevert(ERC7160TL.TooManyTokenURIs.selector);
        c.addTokenUris(1, _strs("b"));
        string[] memory whole = new string[](max + 1);
        for (uint256 i = 0; i <= max; i++) {
            whole[i] = "x";
        }
        c.mint(address(this), "m2");
        vm.expectRevert(ERC7160TL.TooManyTokenURIs.selector);
        c.addTokenUris(2, whole);
        // shared entries don't count toward the own cap
        c.addTokenUris(_strs("all"));
        assertEq(_uris(1).length, max + 2);
    }

    function test_batchOwn_emptyInputsAndExistence() public {
        vm.expectRevert(ERC7160TL.EmptyTokenURIs.selector);
        c.addTokenUris(1, new string[](0));
        vm.expectRevert(ERC7160TL.TokenDoesntExist.selector);
        c.addTokenUris(1, _five());
        c.mint(address(this), "m");
        vm.expectRevert(ERC7160TL.EmptyTokenURI.selector);
        c.addTokenUris(1, _strs("ok", ""));
        assertEq(_uris(1).length, 1);
        // burned token: same as the single-id own-entry path
        c.burn(1);
        vm.expectRevert(ERC7160TL.TokenDoesntExist.selector);
        c.addTokenUris(1, _five());
        vm.expectRevert(ERC7160TL.TokenDoesntExist.selector);
        c.addTokenUris(1, _strs("x"));
    }

    function test_batchOwn_accessControl(address user) public {
        vm.assume(user != address(this) && user != address(0));
        c.mint(user, "m");
        address[] memory users = new address[](1);
        users[0] = user;

        // token owner can't add
        vm.prank(user);
        vm.expectRevert(ERC7160TL.NotOwnerAdminOrMintContract.selector);
        c.addTokenUris(1, _five());

        c.setApprovedMintContracts(users, true);
        vm.prank(user);
        c.addTokenUris(1, _five());
        c.setApprovedMintContracts(users, false);

        c.setRole(c.ADMIN_ROLE(), users, true);
        vm.prank(user);
        c.addTokenUris(1, _five());
        c.setRole(c.ADMIN_ROLE(), users, false);

        c.addTokenUris(1, _five());
        assertEq(_uris(1).length, 16);
    }

    /////////////////////////////////////////////////////////////////////
    // collection-wide entries only cover tokens that existed when added
    /////////////////////////////////////////////////////////////////////

    function test_collectionEntries_beforeAnyMint_revert() public {
        assertEq(c.totalMinted(), 0);
        vm.expectRevert(ERC7160TL.NoTokensMinted.selector);
        c.addCollectionUri("col");
        vm.expectRevert(ERC7160TL.NoTokensMinted.selector);
        c.addTokenUris(_strs("all"));
        // input errors still take precedence
        vm.expectRevert(ERC7160TL.EmptyTokenURI.selector);
        c.addCollectionUri("");
        vm.expectRevert(ERC7160TL.EmptyTokenURIs.selector);
        c.addTokenUris(new string[](0));
        vm.expectRevert(ERC7160TL.EmptyTokenURI.selector);
        c.addTokenUris(_strs("ok", ""));
        // access control still takes precedence
        vm.prank(address(0xBAD));
        vm.expectRevert(ERC7160TL.NotOwnerAdminOrMintContract.selector);
        c.addCollectionUri("col");

        // nothing was stored, so the first entry after minting gets id 0 and covers token 1
        c.mint(address(this), "m1");
        vm.expectEmit(true, true, true, true);
        emit SharedUriAdded(0, 0, true);
        c.addCollectionUri("col");
        assertEq(_uris(1)[1], "col/1");

        // burning every token doesn't reset totalMinted, so additions still work
        c.burn(1);
        assertEq(c.totalMinted(), 1);
        c.addTokenUris(_strs("all"));
    }

    function test_collectionEntries_coverOnlyTokensMintedAtAddition() public {
        c.mint(address(this), "m1"); // 1
        c.addTokenUris(_strs("a1"));
        c.addCollectionUri("c1");
        c.batchMint(address(this), 2, "b"); // 2, 3
        c.addCollectionUri("c2");
        c.mint(address(this), "m4"); // 4

        // token 1 existed for a1, c1 and c2
        string[] memory e1 = new string[](4);
        e1[0] = "m1";
        e1[1] = "a1";
        e1[2] = "c1/1";
        e1[3] = "c2/1";
        _assertUris(1, e1);
        // tokens 2 and 3 existed only for c2
        for (uint256 id = 2; id <= 3; id++) {
            string[] memory u = _uris(id);
            assertEq(u.length, 2);
            assertEq(u[1], _folder("c2", id));
        }
        // token 4 was minted after every collection entry
        assertEq(_uris(4).length, 1);
    }

    function test_collectionEntries_burnedTokensStillCountAsMinted() public {
        c.mint(address(this), "m1");
        c.mint(address(this), "m2");
        c.burn(2);
        // snapshot uses totalMinted (highest minted id), not totalSupply
        c.addCollectionUri("c");
        assertEq(_uris(1)[1], "c/1");
        c.mint(address(this), "m3");
        assertEq(_uris(3).length, 1);
    }

    function test_float_collectionEntryOnlyCoversEarlierMints() public {
        c.mint(address(this), "m1");
        c.setUnpinnedFloatState(true);
        assertEq(c.tokenURI(1), "m1");

        c.addCollectionUri("post");
        assertEq(c.tokenURI(1), "post/1");
        (uint256 index,,) = c.tokenURIs(1);
        assertEq(index, 1);

        // a token minted after "post" floats to its mint uri
        c.mint(address(this), "m2");
        assertEq(c.tokenURI(2), "m2");
        (index,,) = c.tokenURIs(2);
        assertEq(index, 0);

        // an own entry added after mint is shown when floating
        c.addTokenUris(2, _strs("own2"));
        assertEq(c.tokenURI(2), "own2");

        // "post" is not in token 2's list, so it can't be pinned
        vm.expectRevert(ERC7160TL.InvalidTokenURIIndex.selector);
        c.pinTokenURI(2, 2);
    }

    /////////////////////////////////////////////////////////////////////
    // BatchMetadataUpdate ranges
    /////////////////////////////////////////////////////////////////////

    function _countBatchUpdates() internal returns (uint256 n) {
        Vm.Log[] memory logs = vm.getRecordedLogs();
        for (uint256 i = 0; i < logs.length; i++) {
            if (logs[i].topics[0] == BatchMetadataUpdate.selector) n++;
        }
    }

    function test_setUnpinnedFloatState_noBatchUpdateBeforeAnyMint() public {
        vm.recordLogs();
        c.setUnpinnedFloatState(true);
        assertEq(_countBatchUpdates(), 0);
        assertTrue(c.floatWhenUnpinned());

        c.mint(address(this), "m1");
        c.mint(address(this), "m2");
        vm.expectEmit(true, true, true, true);
        emit BatchMetadataUpdate(1, 2);
        c.setUnpinnedFloatState(false);
    }

    function test_updateSharedUri_allEntryEmitsUpToSnapshot() public {
        c.batchMint(address(this), 3, "b"); // 1..3
        c.addCollectionUri("c"); //           shared 0: ALL, covers 1..3
        c.addTokenUris(_strs("a")); //        shared 1: ALL, covers 1..3
        c.addTokenUris(_ids(1, 2), "r"); //   shared 2: RANGE 1..2
        c.batchMint(address(this), 2, "later"); // 4, 5 minted after the ALL entries

        vm.expectEmit(true, true, true, true);
        emit BatchMetadataUpdate(1, 3);
        c.updateSharedUri(0, "c2");
        vm.expectEmit(true, true, true, true);
        emit BatchMetadataUpdate(1, 3);
        c.updateSharedUri(1, "a2");
        vm.expectEmit(true, true, true, true);
        emit BatchMetadataUpdate(1, 2);
        c.updateSharedUri(2, "r2");
        assertEq(_uris(3)[1], "c2/3");
        assertEq(_uris(5).length, 1);
    }

    /////////////////////////////////////////////////////////////////////
    // addTokenUris(uint256[], string): 4.1.2 folder-index naming
    /////////////////////////////////////////////////////////////////////

    function test_addTokenUris_singleId_isBaseUriSlashZero() public {
        c.mint(address(this), "m1");
        vm.expectEmit(true, true, true, true);
        emit MetadataUpdate(1);
        c.addTokenUris(_ids(1), "single");
        string[] memory u = _uris(1);
        assertEq(u.length, 2);
        assertEq(u[1], "single/0");
        // stored as an own entry, so it can be updated with updateTokenUri
        c.updateTokenUri(1, 1, "changed");
        assertEq(_uris(1)[1], "changed");
    }

    function test_addTokenUris_consecutiveIds_folderIndex() public {
        c.batchMint(address(this), 10, "b"); // 1..10
        uint256[] memory ids = new uint256[](4);
        for (uint256 i = 0; i < 4; i++) {
            ids[i] = 5 + i; // 5..8
        }
        vm.expectEmit(true, true, true, true);
        emit SharedUriAdded(0, 1, false);
        vm.expectEmit(true, true, true, true);
        emit BatchMetadataUpdate(5, 8);
        c.addTokenUris(ids, "folder");
        for (uint256 id = 1; id <= 10; id++) {
            string[] memory u = _uris(id);
            if (id >= 5 && id <= 8) {
                assertEq(u.length, 2);
                assertEq(u[1], _folder("folder", id - 5));
            } else {
                assertEq(u.length, 1);
            }
        }
    }

    function test_addTokenUris_nonConsecutiveIds_folderIndex() public {
        c.batchMint(address(this), 10, "b");
        uint256[] memory ids = _ids(9, 2, 6);
        vm.recordLogs();
        c.addTokenUris(ids, "folder");
        Vm.Log[] memory logs = vm.getRecordedLogs();
        for (uint256 i = 0; i < logs.length; i++) {
            assertTrue(logs[i].topics[0] != SharedUriAdded.selector);
        }
        assertEq(_uris(9)[1], "folder/0");
        assertEq(_uris(2)[1], "folder/1");
        assertEq(_uris(6)[1], "folder/2");
        assertEq(_uris(3).length, 1);

        // descending consecutive ids are not a range either
        c.addTokenUris(_ids(4, 3), "desc");
        assertEq(_uris(4)[1], "desc/0");
        assertEq(_uris(3)[1], "desc/1");
    }

    function test_addTokenUris_sameIndexNamingFromMintContract() public {
        c.batchMint(address(this), 5, "b");
        address[] memory minters = new address[](1);
        minters[0] = address(0xBEEF);
        c.setApprovedMintContracts(minters, true);
        vm.prank(address(0xBEEF));
        c.addTokenUris(_ids(2, 3, 4), "m");
        assertEq(_uris(2)[1], "m/0");
        assertEq(_uris(3)[1], "m/1");
        assertEq(_uris(4)[1], "m/2");
    }

    function test_addCollectionUri_stillAppendsTokenId() public {
        c.batchMint(address(this), 3, "b");
        c.addCollectionUri("col");
        for (uint256 id = 1; id <= 3; id++) {
            assertEq(_uris(id)[1], _folder("col", id));
        }
    }

    function test_caps_unchanged() public view {
        assertEq(c.MAX_SHARED_URIS(), 1000);
        assertEq(c.MAX_TOKEN_URIS(), 1000);
    }

    /////////////////////////////////////////////////////////////////////
    // shared entry & index resolution getters
    /////////////////////////////////////////////////////////////////////

    function test_sharedEntryGetters_and_resolveTokenUriIndex() public {
        assertEq(c.getSharedEntryCount(), 0);
        vm.expectRevert(ERC7160TL.SharedURIDoesntExist.selector);
        c.getSharedEntry(0);

        c.batchMint(address(this), 3, "b"); // 1..3
        c.addTokenUris(1, _strs("own1")); // token 1 index 1 -> own ref 1
        c.addTokenUris(_strs("all1")); // shared 0 -> ALL, appendId=false, to=3
        c.addTokenUris(_ids(2, 3), "range"); // shared 1 -> RANGE, appendId=false, 2..3
        c.addCollectionUri("col"); // shared 2 -> ALL, appendId=true, to=3
        c.addTokenUris(1, _strs("own2")); // token 1 index 4 -> own ref 2

        assertEq(c.getSharedEntryCount(), 3);

        (uint8 scope, bool appendId, uint112 fromId, uint112 toId, string memory uri) = c.getSharedEntry(0);
        assertEq(scope, 0);
        assertFalse(appendId);
        assertEq(fromId, 0);
        assertEq(toId, 3);
        assertEq(uri, "all1");

        (scope, appendId, fromId, toId, uri) = c.getSharedEntry(1);
        assertEq(scope, 1);
        assertFalse(appendId);
        assertEq(fromId, 2);
        assertEq(toId, 3);
        assertEq(uri, "range");

        (scope, appendId, fromId, toId, uri) = c.getSharedEntry(2);
        assertEq(scope, 0);
        assertTrue(appendId);
        assertEq(fromId, 0);
        assertEq(toId, 3);
        assertEq(uri, "col");

        vm.expectRevert(ERC7160TL.SharedURIDoesntExist.selector);
        c.getSharedEntry(3);

        // token 1 uris: [0: b/0, 1: own1, 2: all1 (shared 0), 3: col/1 (shared 2), 4: own2]
        (bool isShared, uint256 ref) = c.resolveTokenUriIndex(1, 0);
        assertFalse(isShared);
        assertEq(ref, 0);

        (isShared, ref) = c.resolveTokenUriIndex(1, 1);
        assertFalse(isShared);
        assertEq(ref, 1);

        (isShared, ref) = c.resolveTokenUriIndex(1, 2);
        assertTrue(isShared);
        assertEq(ref, 0);

        (isShared, ref) = c.resolveTokenUriIndex(1, 3);
        assertTrue(isShared);
        assertEq(ref, 2);

        (isShared, ref) = c.resolveTokenUriIndex(1, 4);
        assertFalse(isShared);
        assertEq(ref, 2);

        // token 2 uris: [0: b/1, 1: all1 (shared 0), 2: range/0 (shared 1), 3: col/2 (shared 2)]
        (isShared, ref) = c.resolveTokenUriIndex(2, 2);
        assertTrue(isShared);
        assertEq(ref, 1);

        // eventless UI update flow: resolve -> inspect -> updateSharedUri
        c.updateSharedUri(ref, "range-v2");
        (,,,, uri) = c.getSharedEntry(ref);
        assertEq(uri, "range-v2");
        assertEq(_uris(2)[2], "range-v2/0");
        assertEq(_uris(3)[2], "range-v2/1");

        // out-of-range index and non-existent/burned tokens revert
        vm.expectRevert(ERC7160TL.InvalidTokenURIIndex.selector);
        c.resolveTokenUriIndex(1, 5);
        vm.expectRevert(ERC7160TL.TokenDoesntExist.selector);
        c.resolveTokenUriIndex(99, 0);
        c.burn(3);
        vm.expectRevert(ERC7160TL.TokenDoesntExist.selector);
        c.resolveTokenUriIndex(3, 0);
    }

    function test_cap_sharedUris_rangeFallback_noSharedEvent_and_burnedReverts() public {
        c.batchMint(address(this), 3, "b"); // 1..3
        uint256 max = c.MAX_SHARED_URIS();
        string[] memory batch = new string[](100);
        for (uint256 i = 0; i < 100; i++) {
            batch[i] = "s";
        }
        for (uint256 i = 0; i < max / 100; i++) {
            c.addTokenUris(batch);
        }

        // consecutive ids fall back to own entries: no SharedUriAdded, own entries updatable per-token
        vm.recordLogs();
        c.addTokenUris(_ids(1, 2), "fb");
        Vm.Log[] memory logs = vm.getRecordedLogs();
        for (uint256 i = 0; i < logs.length; i++) {
            assertTrue(logs[i].topics[0] != SharedUriAdded.selector);
        }
        (bool isShared,) = c.resolveTokenUriIndex(1, max + 1);
        assertFalse(isShared);
        c.updateTokenUri(1, max + 1, "fb-1-edited");
        assertEq(_uris(1)[max + 1], "fb-1-edited");
        assertEq(_uris(2)[max + 1], "fb/1");

        // fallback path enforces existence on burned tokens just like non-range own entries
        c.burn(2);
        vm.expectRevert(ERC7160TL.TokenDoesntExist.selector);
        c.addTokenUris(_ids(1, 2, 3), "fb2");
    }

    function test_addTokenUris_collectionOverCapBeforeMint_revertsNoTokensMinted() public {
        uint256 max = c.MAX_SHARED_URIS();
        string[] memory batch = new string[](max + 1);
        for (uint256 i = 0; i < max + 1; i++) {
            batch[i] = "s";
        }
        vm.expectRevert(ERC7160TL.NoTokensMinted.selector);
        c.addTokenUris(batch);
    }
}
