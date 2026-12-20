// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Initializable} from "@openzeppelin-contracts-upgradeable-5.6.1/proxy/utils/Initializable.sol";
import {Strings} from "@openzeppelin-contracts-5.6.1/utils/Strings.sol";
import {IERC165} from "@openzeppelin-contracts-5.6.1/utils/introspection/IERC165.sol";
import {IRenderingContract} from "../interfaces/IRenderingContract.sol";

/// @title Standard Rendering Contract
/// @notice A rendering contract that maps a base uri to token id
/// @dev Base uri should NOT end in a slash and should point to a folder of files of the format `<tokenId>`
/// @dev Deployable directly or as an ERC-1167 minimal proxy clone (call `initialize` after cloning)
/// @dev EXTENDING: this contract is meant to be inherited. External functions are `public virtual`, storage is
///      `internal`, and the hooks `_tokenURI`, `_checkNftContract`, `_setBaseUri` and
///      `__StandardRenderingContract_init` are `internal virtual`. A child contract can:
///        - write its own initializer that calls `__StandardRenderingContract_init(...)` (guarded by
///          `initializer`) to add its own setup. If it keeps the parent `initialize`, callers can still use it.
///          If the child's extra setup is mandatory, override the parent `initialize(...)` and make it revert,
///          so a clone cannot be front-run by calling the parent initializer before the child's setup;
///        - override `_tokenURI` to change what is returned without touching the nft-contract caller check;
///        - override `_checkNftContract` to change who may call `tokenURI`;
///        - override `supportsInterface` and call `super.supportsInterface(interfaceId)` to add interface ids.
///      Child storage must be appended after the parent storage; don't reorder parent variables.
/// @author mpeyfuss
/// @custom:version 4.2.0
contract StandardRenderingContract is Initializable, IRenderingContract {
    /////////////////////////////////////////////////////////////////////
    // TYPES
    /////////////////////////////////////////////////////////////////////

    using Strings for uint256;

    /////////////////////////////////////////////////////////////////////
    // STORAGE
    /////////////////////////////////////////////////////////////////////

    address public nftContract;
    string internal _baseUri;

    /////////////////////////////////////////////////////////////////////
    // EVENTS
    /////////////////////////////////////////////////////////////////////

    event BaseUriSet(string baseUri);

    /////////////////////////////////////////////////////////////////////
    // ERRORS
    /////////////////////////////////////////////////////////////////////

    error InvalidAddress();
    error NotNftContract();

    /////////////////////////////////////////////////////////////////////
    // CONSTRUCTOR
    /////////////////////////////////////////////////////////////////////

    /// @param disable Boolean to disable initialization for the implementation contract
    constructor(bool disable) {
        if (disable) _disableInitializers();
    }

    /////////////////////////////////////////////////////////////////////
    // INITIALIZER
    /////////////////////////////////////////////////////////////////////

    /// @param initNftContract The nft contract this renderer serves
    /// @param initBaseUri The base uri (should NOT end in a slash)
    function initialize(address initNftContract, string memory initBaseUri) public virtual initializer {
        __StandardRenderingContract_init(initNftContract, initBaseUri);
    }

    /// @notice Initialization logic for StandardRenderingContract
    /// @dev Call this from a child's initializer (the child initializer must be guarded by `initializer`)
    /// @param initNftContract The nft contract this renderer serves
    /// @param initBaseUri The base uri (should NOT end in a slash)
    function __StandardRenderingContract_init(address initNftContract, string memory initBaseUri)
        internal
        virtual
        onlyInitializing
    {
        if (initNftContract == address(0) || initNftContract.code.length == 0) revert InvalidAddress();
        nftContract = initNftContract;
        _setBaseUri(initBaseUri);
    }

    /////////////////////////////////////////////////////////////////////
    // TOKEN URI FUNCTION
    /////////////////////////////////////////////////////////////////////

    /// @inheritdoc IRenderingContract
    /// @dev Checks the caller with `_checkNftContract`, then returns `_tokenURI(tokenId)`
    function tokenURI(uint256 tokenId) public view virtual returns (string memory) {
        _checkNftContract();
        return _tokenURI(tokenId);
    }

    /////////////////////////////////////////////////////////////////////
    // READ FUNCTIONS
    /////////////////////////////////////////////////////////////////////

    /// @notice Function to get the base uri used to build each token pointer (`<baseUri>/<tokenId>`)
    function getBaseUri() public view virtual returns (string memory) {
        return _baseUri;
    }

    /////////////////////////////////////////////////////////////////////
    // ERC-165
    /////////////////////////////////////////////////////////////////////

    /// @inheritdoc IERC165
    function supportsInterface(bytes4 interfaceId) public view virtual returns (bool) {
        return interfaceId == type(IERC165).interfaceId || interfaceId == type(IRenderingContract).interfaceId;
    }

    /////////////////////////////////////////////////////////////////////
    // INTERNAL FUNCTIONS
    /////////////////////////////////////////////////////////////////////

    /// @notice Reverts unless the caller is the nft contract this renderer serves
    /// @dev Override to change who may call `tokenURI`
    function _checkNftContract() internal view virtual {
        if (msg.sender != nftContract) revert NotNftContract();
    }

    /// @notice Builds the uri for a token, without the caller check
    /// @dev Override to change rendering
    function _tokenURI(uint256 tokenId) internal view virtual returns (string memory) {
        return string(abi.encodePacked(_baseUri, "/", tokenId.toString()));
    }

    /// @notice Sets the base uri and emits BaseUriSet
    function _setBaseUri(string memory baseUri) internal virtual {
        _baseUri = baseUri;
        emit BaseUriSet(baseUri);
    }
}
