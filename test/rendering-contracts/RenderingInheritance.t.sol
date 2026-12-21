// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import "forge-std-1.14.0/Test.sol";
import {Initializable} from "@openzeppelin-contracts-upgradeable-5.6.1/proxy/utils/Initializable.sol";
import {Clones} from "@openzeppelin-contracts-5.6.1/proxy/Clones.sol";
import {ERC721TL} from "src/erc-721/ERC721TL.sol";
import {StandardRenderingContract} from "src/rendering-contracts/StandardRenderingContract.sol";
import {EditionRenderingContract} from "src/rendering-contracts/EditionRenderingContract.sol";
import {GenArtRenderingContract} from "src/rendering-contracts/GenArtRenderingContract.sol";

/// @dev Child of StandardRenderingContract: adds a field in its own initializer, appends ".json" in _tokenURI,
///      reports an extra interface id, and reuses _setBaseUri.
contract ChildStandardRenderer is StandardRenderingContract {
    bytes4 public constant CHILD_INTERFACE_ID = 0x12345678;

    uint256 internal _suffixVersion;

    event SuffixVersionSet(uint256 version);

    constructor(bool disable) StandardRenderingContract(disable) {}

    /// @dev Own initializer: chains the parent init, then sets the child's field
    function initialize(address initNftContract, string memory initBaseUri, uint256 suffixVersion) public initializer {
        __StandardRenderingContract_init(initNftContract, initBaseUri);
        _suffixVersion = suffixVersion;
        emit SuffixVersionSet(suffixVersion);
    }

    function suffixVersion() external view returns (uint256) {
        return _suffixVersion;
    }

    /// @dev Exposes the internal base uri and the internal setter to show children can use them
    function childBaseUri() external view returns (string memory) {
        return _baseUri;
    }

    function childSetBaseUri(string memory baseUri) external {
        _setBaseUri(baseUri);
    }

    function _tokenURI(uint256 tokenId) internal view virtual override returns (string memory) {
        return string(abi.encodePacked(super._tokenURI(tokenId), ".json"));
    }

    function supportsInterface(bytes4 interfaceId) public view virtual override returns (bool) {
        return super.supportsInterface(interfaceId) || interfaceId == CHILD_INTERFACE_ID;
    }
}

/// @dev Child of EditionRenderingContract with its own initializer and a _tokenURI override.
///      The caller gate (`tokenURI`, `_checkNftContract`) is not virtual, so it can't be overridden.
contract ChildEditionRenderer is EditionRenderingContract {
    constructor(bool disable) EditionRenderingContract(disable) {}

    function initializeFromChild(address initNftContract, string memory initUri) public initializer {
        __EditionRenderingContract_init(initNftContract, initUri);
    }

    function _tokenURI(uint256 tokenId) internal view virtual override returns (string memory) {
        return string(abi.encodePacked(super._tokenURI(tokenId), "?edition"));
    }
}

/// @dev Child of GenArtRenderingContract that adds its own setter for EXTRA_SENDER, reusing the internal setter.
///      `_isApprovedSender` and the parent setters are not virtual, so the parent's caller checks can't be changed.
contract ChildGenArtRenderer is GenArtRenderingContract {
    error NotExtraSender();

    address public immutable EXTRA_SENDER;

    constructor(bool disable, address extraSender) GenArtRenderingContract(disable) {
        EXTRA_SENDER = extraSender;
    }

    function initialize(address initNftContract, string memory initBaseUri, uint256 marker) public initializer {
        __GenArtRenderingContract_init(initNftContract, initBaseUri);
        _extraMarker = marker;
    }

    uint256 internal _extraMarker;

    function extraMarker() external view returns (uint256) {
        return _extraMarker;
    }

    /// @dev The child's own entry point does its own caller check
    function extraSetBaseUri(string calldata newBaseUri) external {
        if (msg.sender != EXTRA_SENDER) revert NotExtraSender();
        _setBaseUri(newBaseUri);
    }
}

contract RenderingInheritanceTest is Test {
    event BaseUriSet(string baseUri);
    event UriSet(string uri);
    event BatchMetadataUpdate(uint256 _fromTokenId, uint256 _toTokenId);

    ERC721TL public nft;
    address public constant EXTRA = address(0xE47A);

    function setUp() public {
        address[] memory admins = new address[](0);
        nft = new ERC721TL(false);
        nft.initialize("Test721", "T721", address(this), 1000, address(this), admins, true, address(0), 0, address(0));
        nft.mint(address(this), "test1");
        nft.mint(address(this), "test2");
    }

    /////////////////////////////////////////////////////////////////////
    // StandardRenderingContract child
    /////////////////////////////////////////////////////////////////////

    function _deployChild() internal returns (ChildStandardRenderer) {
        ChildStandardRenderer child = new ChildStandardRenderer(false);
        child.initialize(address(nft), "ipfs://child-base", 7);
        return child;
    }

    function test_child_initChaining() public {
        ChildStandardRenderer child = new ChildStandardRenderer(false);

        vm.expectEmit(true, true, true, true, address(child));
        emit BaseUriSet("ipfs://child-base");
        child.initialize(address(nft), "ipfs://child-base", 7);

        // parent state set by __StandardRenderingContract_init
        assertEq(child.nftContract(), address(nft));
        assertEq(child.getBaseUri(), "ipfs://child-base");
        assertEq(child.childBaseUri(), "ipfs://child-base");
        // child state set by its own initializer
        assertEq(child.suffixVersion(), 7);
    }

    function test_child_initChaining_rejectsInvalidNft() public {
        ChildStandardRenderer child = new ChildStandardRenderer(false);
        vm.expectRevert(StandardRenderingContract.InvalidAddress.selector);
        child.initialize(address(0), "ipfs://child-base", 7);
    }

    function test_child_parentInitializeStillWorks() public {
        // the inherited parent initializer is still callable and sets the parent state only
        ChildStandardRenderer child = new ChildStandardRenderer(false);
        child.initialize(address(nft), "ipfs://parent-init");
        assertEq(child.getBaseUri(), "ipfs://parent-init");
        assertEq(child.suffixVersion(), 0);
    }

    function test_child_tokenURIOverride() public {
        ChildStandardRenderer child = _deployChild();
        nft.setRenderingContract(address(child));

        assertEq(nft.tokenURI(1), "ipfs://child-base/1.json");
        assertEq(nft.tokenURI(2), "ipfs://child-base/2.json");
    }

    function test_child_gateStillEnforced() public {
        ChildStandardRenderer child = _deployChild();

        vm.expectRevert(StandardRenderingContract.NotNftContract.selector);
        child.tokenURI(1);

        vm.prank(address(nft));
        assertEq(child.tokenURI(1), "ipfs://child-base/1.json");
    }

    function test_child_supportsInterfaceExtended() public {
        ChildStandardRenderer child = _deployChild();

        assertTrue(child.supportsInterface(0x01ffc9a7)); // ERC-165, from parent
        assertTrue(child.supportsInterface(0xc87b56dd)); // IRenderingContract, from parent
        assertTrue(child.supportsInterface(0x12345678)); // child id
        assertFalse(child.supportsInterface(0xffffffff));
    }

    function test_child_doubleInitReverts() public {
        ChildStandardRenderer child = _deployChild();

        vm.expectRevert(Initializable.InvalidInitialization.selector);
        child.initialize(address(nft), "ipfs://again", 8);

        vm.expectRevert(Initializable.InvalidInitialization.selector);
        child.initialize(address(nft), "ipfs://again");
    }

    function test_child_parentInitThenChildInitReverts() public {
        ChildStandardRenderer child = new ChildStandardRenderer(false);
        child.initialize(address(nft), "ipfs://parent-init");

        vm.expectRevert(Initializable.InvalidInitialization.selector);
        child.initialize(address(nft), "ipfs://child-base", 7);
    }

    function test_child_implementationConstructorDisable() public {
        ChildStandardRenderer impl = new ChildStandardRenderer(true);

        vm.expectRevert(Initializable.InvalidInitialization.selector);
        impl.initialize(address(nft), "ipfs://child-base", 7);

        // a clone of the disabled implementation can still be initialized
        ChildStandardRenderer clone = ChildStandardRenderer(Clones.clone(address(impl)));
        clone.initialize(address(nft), "ipfs://child-base", 7);
        assertEq(clone.suffixVersion(), 7);
        vm.prank(address(nft));
        assertEq(clone.tokenURI(2), "ipfs://child-base/2.json");
    }

    function test_child_reusesInternalSetter() public {
        ChildStandardRenderer child = _deployChild();

        vm.expectEmit(true, true, true, true, address(child));
        emit BaseUriSet("ipfs://reset");
        child.childSetBaseUri("ipfs://reset");

        vm.prank(address(nft));
        assertEq(child.tokenURI(1), "ipfs://reset/1.json");
    }

    /////////////////////////////////////////////////////////////////////
    // EditionRenderingContract child
    /////////////////////////////////////////////////////////////////////

    function test_editionChild_initAndTokenURIOverride() public {
        ChildEditionRenderer child = new ChildEditionRenderer(false);

        vm.expectEmit(true, true, true, true, address(child));
        emit UriSet("ipfs://edition");
        child.initializeFromChild(address(nft), "ipfs://edition");

        assertEq(child.nftContract(), address(nft));
        assertEq(child.getUri(), "ipfs://edition");
        // gate can't be overridden: only the nft contract may call tokenURI
        vm.expectRevert(EditionRenderingContract.NotNftContract.selector);
        child.tokenURI(1);
        vm.prank(address(nft));
        assertEq(child.tokenURI(1), "ipfs://edition?edition");

        vm.expectRevert(Initializable.InvalidInitialization.selector);
        child.initializeFromChild(address(nft), "ipfs://edition");

        ChildEditionRenderer impl = new ChildEditionRenderer(true);
        vm.expectRevert(Initializable.InvalidInitialization.selector);
        impl.initialize(address(nft), "ipfs://edition");
    }

    /////////////////////////////////////////////////////////////////////
    // GenArtRenderingContract child
    /////////////////////////////////////////////////////////////////////

    function test_genArtChild_initChainingAndOwnSetter() public {
        ChildGenArtRenderer child = new ChildGenArtRenderer(false, EXTRA);
        child.initialize(address(nft), "https://render-gen-art.com", 42);
        nft.setRenderingContract(address(child));

        assertEq(child.nftContract(), address(nft));
        assertEq(child.getBaseUri(), "https://render-gen-art.com");
        assertEq(child.getActiveScriptVersion(), 1);
        assertEq(child.extraMarker(), 42);

        // extra sender can use the child's own setter, which refreshes metadata through the internal setter
        vm.expectEmit(true, true, true, true, address(nft));
        emit BatchMetadataUpdate(1, 2);
        vm.expectEmit(true, true, true, true, address(child));
        emit BaseUriSet("ipfs://extra-cid");
        vm.prank(EXTRA);
        child.extraSetBaseUri("ipfs://extra-cid");
        assertEq(nft.tokenURI(1), "ipfs://extra-cid/1");

        // but not the parent setters, whose caller check can't be overridden
        vm.prank(EXTRA);
        vm.expectRevert(GenArtRenderingContract.NotApprovedSender.selector);
        child.setBaseUri("ipfs://nope");

        // and others can't use the child's setter
        vm.prank(address(0xBEEF));
        vm.expectRevert(ChildGenArtRenderer.NotExtraSender.selector);
        child.extraSetBaseUri("ipfs://nope");

        // owner still allowed via super
        child.setScriptUri("ipfs://script");
        assertEq(child.getScriptUri(), "ipfs://script");

        // others still rejected
        vm.prank(address(0xBEEF));
        vm.expectRevert(GenArtRenderingContract.NotApprovedSender.selector);
        child.setBaseUri("ipfs://nope");

        vm.expectRevert(Initializable.InvalidInitialization.selector);
        child.initialize(address(nft), "https://other", 1);

        ChildGenArtRenderer impl = new ChildGenArtRenderer(true, EXTRA);
        vm.expectRevert(Initializable.InvalidInitialization.selector);
        impl.initialize(address(nft), "https://render-gen-art.com", 1);
    }

    function test_genArtChild_gateStillEnforced() public {
        ChildGenArtRenderer child = new ChildGenArtRenderer(false, EXTRA);
        child.initialize(address(nft), "https://render-gen-art.com", 1);

        vm.expectRevert(GenArtRenderingContract.NotNftContract.selector);
        child.tokenURI(1);
    }
}
