# Transient Labs Creator Contracts
A repository for Transient Labs Creator Contracts

## Deployments
See `deployments.json` for latest deployments

## Core Features
### Ownership & Access
We have implemented an `OwnableAccessControlUpgradeable` that is similar to OpenZeppelin's Access Control contract, but with the Ownable interface added in. There is also a custom admin and mint contract privileges. Admins are able to perform actions on behalf of the creator (contract owner). Approved mint contracts are allowed to mint NFTs or add metadata (ERC7160TL).

### Creator Royalties
ERC-2981 is used as it is the on-chain royalty specification used to return a royalty payout address and the royalty amount to pay based on the sale price. 

For each contract, there is a default royalty specification set that can be altered if needed. There are also individual token overrides in case of collaboration or anything like that.

As of version 4.1.0, royalties are capped at 10%.

### Limit Break's Creator Token Standard
Version 4 introduced Limit Break's Creator Token Standard, which can be used to enforce royalties by blocking transfers from unapproved operators. If the transfer validator is set to the zero-address, it cannot be subsequently set to a value. The zero address specifies that the artist permanently accepts optional royalties.

### Story Inscriptions
The ability to add human provenance to the blockchain to fully tell the story behind a token. See more [here](https://github.com/Transient-Labs/tl-story-inscriptions)

### NFT Delegation Integration
There are NFT delegation protocols in use today, such as [delegate.xyz](https://delegate.xyz), and more coming. Our creator contrats (ERC-721 based) have the ability to integrate with a delegation registry that aggregates and checks against popular delegation protocols. Right now, that is just delegate.xyz, but can expand to include others as well. 

We only use NFT delegation for NFT ownership utility that does not affect ownership. So this means that NFT delegation is not used for transfers and approvals. It is used for features like
- story inscriptions
- multi-metadata pinning & unpinning

## Contract Types
### ERC721TL
Our core ERC-721 creator contract.

### ERC1155TL
Our core ERC-1155 creator contract.

### ERC7160TL
Our [ERC-7160](https://eips.ethereum.org/EIPS/eip-7160) contract lets collectors pin an entry in a token's metadata list. Unpinned tokens display the mint URI by default or the latest entry when floating is enabled. As of 4.2.0, ERC7160TL is the only multi-metadata contract for new deployments. ERC7160TLEditions is deprecated.

The contract owner, admins and approved mint contracts can call `addTokenUris(tokenIds, baseUri)`. As in 4.1.2, the token at position `i` gets `baseUri/i`. Use a folder URI without a trailing slash. Token IDs can repeat and appear in any order.

For example, `addTokenUris([7, 3, 7], "ar://folder")` adds `ar://folder/0` and `ar://folder/2` to token 7 and `ar://folder/1` to token 3. To give several tokens the same metadata, have their numbered paths resolve to the same JSON.

Each token has a mint URI at index 0 and up to 512 additional URIs in insertion order. Every occurrence of a token ID counts toward its limit. If any token exceeds the limit, the entire call reverts.

#### Correcting metadata

Each `batchMint`, `airdrop` and `addTokenUris` call creates a separate folder, even when two calls use the same URI. Save the zero-based `baseUriIndex` from the `BaseUriAdded(baseUriIndex, baseUri)` event. This index identifies a folder across the collection. A token's entry index identifies a position in its own `tokenURIs` list.

Only the contract owner or an admin can make corrections. Pins keep their indices and corrections remain available at the 512-addition limit.

- `updateBaseUri(baseUriIndex, newBaseUri)` replaces the folder and keeps each file number. Existing individual overrides take precedence. This emits `BaseUriUpdated` and a single ERC-4906 `BatchMetadataUpdate(1, totalMinted())` because a folder can cover nonconsecutive IDs.
- `updateTokenUri(tokenId, index, newUri)` sets one entry to the exact nonempty URI supplied and emits `MetadataUpdate(tokenId)`. This works for the mint URI at index 0 and all added entries. **An individually edited entry stops following its folder permanently.** To revise it, call `updateTokenUri` again.

For example, suppose the call with `[7, 3, 7]` above is the first addition for both tokens and emits folder index 5. After `updateTokenUri(7, 2, "ar://custom")` and `updateBaseUri(5, "ar://fixed")`, token 7's two additions resolve to `ar://fixed/0` and `ar://custom`. Token 3's addition resolves to `ar://fixed/1`.

Use a fresh implementation for 4.2.0. The ERC7160TL batch and metadata storage layouts changed.

## Rendering Contracts
Rendering contracts (`src/rendering-contracts/`) externalize `tokenURI` logic. When a creator contract has a rendering contract set, its `tokenURI(tokenId)` delegates to the renderer's `tokenURI(tokenId)`. All renderers implement `IRenderingContract` and advertise it via ERC-165, so backends/indexers can detect them by reading `renderingContract()` on the NFT. Like the creator contracts, they are deployable directly or as immutable [ERC-1167](https://eips.ethereum.org/EIPS/eip-1167) clones — call `initialize(...)` after cloning.

### StandardRenderingContract
Maps a base uri to each token, returning `<baseUri>/<tokenId>`. The base uri is set once at `initialize` and is immutable thereafter.

### EditionRenderingContract
Returns a single shared uri for every token in the collection. The uri is set once at `initialize` and is immutable thereafter.

### GenArtRenderingContract
A renderer for generative art (ERC721TL only). `tokenURI` returns a stable `<baseUri>/<tokenId>` pointer while the mint entropy that drives the art is injected off-chain as URL query params (it is cheap to derive from mint-transaction data and is therefore not stored on-chain). It additionally supports a mutable `baseUri` (e.g. to repoint to a frozen `ipfs://<CID>` bundle after mint-out), per-token artist `ExtraParams`, curated per-token `Seed` overrides for collector-driven drops, a permanent on-chain archive of the generative script stored in event logs (`storeScriptChunk`, reassembled off-chain in ascending `chunkIndex` order), and a canonical `activeScriptVersion` pointer. It advertises `IGenArtRenderingContract` via ERC-165 so indexers can distinguish it from a standard/edition renderer. Mutators emit ERC-4906 metadata updates on the NFT so marketplaces refresh.

### Access & composability
Renderer state changes are gated by deferring to the served NFT: the caller must be the NFT's `owner()` or hold `ADMIN_ROLE` on it. The renderers keep no access list of their own, so additional systems compose by being granted `ADMIN_ROLE` on the NFT — for example an admin param-helper, or a collector-seed forwarder that verifies `ownerOf(tokenId)` before calling `setSeed`. Because `ADMIN_ROLE` is NFT-wide (full creator-admin power, not a rendering-scoped subset), only grant it to trusted contracts.

### Deploying a stock renderer
The repository includes three ready-to-deploy implementations. Use `FOLDER=src/rendering-contracts` and set `CONTRACT` to `StandardRenderingContract`, `EditionRenderingContract` or `GenArtRenderingContract`. The contracts ending in `Base` are abstract and intended for inheritance.

For a clone implementation, set `CONSTRUCTOR_ARGS` in `.env` to the output of `cast abi-encode 'constructor(bool)' true`. This disables initialization on the implementation. With the deployment environment configured, the following command **broadcasts to all configured testnets**.

```sh
make deploy_testnets FOLDER=src/rendering-contracts CONTRACT=StandardRenderingContract
```

Create and initialize each clone in one transaction with `initialize(nftAddress, uri)`. Standard and GenArt take a base URI, while Edition takes the complete URI. For a standalone instance, deploy with `disable = false` and initialize it in the same transaction.

### Building a custom renderer
Each renderer file exports an abstract base and a deployable contract. Inherit `StandardRenderingContractBase`, `EditionRenderingContractBase` or `GenArtRenderingContractBase` to define your own initializer. Only the deployable wrappers provide `initialize(address,string)`. Adding a different signature to a wrapper would leave both entry points available.

For example, this renderer requires a suffix at initialization and appends it to each token's URI.

```solidity
// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {StandardRenderingContractBase} from "src/rendering-contracts/StandardRenderingContract.sol";

contract SuffixRenderer is StandardRenderingContractBase {
    string private _suffix;

    constructor(bool disable) StandardRenderingContractBase(disable) {}

    function initialize(address nft, string calldata baseUri, string calldata suffix) external initializer {
        __StandardRenderingContract_init(nft, baseUri);
        _suffix = suffix;
    }

    function _tokenURI(uint256 tokenId) internal view override returns (string memory) {
        return string.concat(super._tokenURI(tokenId), _suffix);
    }
}
```

The base checks the NFT caller before invoking `_tokenURI`. If a child exposes new functions that call internal setters, those functions must check permissions themselves. For clones, deploy the implementation with `disable = true` and initialize each clone in the transaction that creates it.

Each base stores its state in a distinct [ERC-7201 namespace](https://eips.ethereum.org/EIPS/eip-7201), leaving ordinary storage slots available to child contracts. The layout changed in 4.2.0. Use a fresh deployment for this version. Solidity code referencing custom error selectors should use the declaring base, for example `StandardRenderingContractBase.InvalidAddress.selector`.

## Interfaces (ERC-165)
As of 4.2.0, new capabilities get their own small ERC-165 interfaces instead of extending `IERC721TL`:
- `IERC721TL` (`src/erc-721/IERC721TL.sol`, `0xd294c531`) is frozen and must not change. ERC721TL and ERC7160TL keep reporting it.
- `IERC721TLSupply` (`src/erc-721/IERC721TLSupply.sol`, `0x62b7a7e8`): `totalSupply`, `totalMinted`, `totalBurned`. Reported by ERC721TL, ERC7160TL and TRACE.
- `IMutableMetadata` (`src/interfaces/IMutableMetadata.sol`, `0x34081aa0`) gains `lockRenderingContract`, `renderingContractLocked`, the `RenderingContractLocked` event and the `RenderingContractIsLocked` error. ERC721TL reports the new id and the previous id `0xa5edeaad`, since it still implements everything in the previous version. Locking only freezes which rendering contract is used, not the renderer's own settings or `updateTokenUri`.
- `IERC7160TL` (`src/erc-721/multi-metadata/IERC7160TL.sol`, `0x137a96a1`): the TL-specific ERC-7160 functions (`addTokenUris`, `updateTokenUri`, `setUnpinnedFloatState`). Reported by ERC7160TL only. The standard `IERC7160` (`0x06e1bc5b`) is unchanged.
- `ISharedMetadata` (`src/erc-721/multi-metadata/ISharedMetadata.sol`, `0x4b1f5561`) exposes `updateBaseUri` on ERC7160TL.

## Proxy Deployments
We use immutable [ERC-1167](https://eips.ethereum.org/EIPS/eip-1167) proxies for creators to deploy contracts in a cheap and immutable way. Non-upgradeable [ERC-1967](https://eips.ethereum.org/EIPS/eip-1967) proxies can also be used. These contracts are not meant to be upgraded as changes may not be upgrade friendly (i.e. storage layout may break between versions).

## Running Tests
1. Install [foundry](getfoundry.sh)
2. Run `make install` or `make update`
3. Run `make test-*`

Build and verify all contracts with solc 0.8.30 and the optimizer enabled at 6,900 runs, as configured in `foundry.toml`.

## Explorer verification
Both `make deploy_testnets` and `make deploy_mainnets` broadcast transactions and then run verification. Before deploying, configure the RPC URLs and explorer keys listed in `sample.env`. If you have an existing `.env`, rename `ETHERSCAN_KEY` to `ETHERSCAN_API_KEY` and add `BLOCKSCOUT_API_KEY`.

Shape, Shape Sepolia and Robinhood testnet use Blockscout. Robinhood mainnet and all configured Ethereum, Arbitrum and Base networks use Etherscan V2.

## Building InitCode for the TL Universal Deployer
1. Navigate the the contract type you want to deploy
2. Look at the initialize function to see the function signature
3. Run `cast calldata "<function-signature-here>" <constructor-args-here>`

Example: `cast calldata "initialize(string,string,string,address,uint256,address,address[],bool,address)" "The Enchanted Hour" "RK" "" 0x77B35947d508012589a91CA4c9d168824376Cc7D 1000 0x77B35947d508012589a91CA4c9d168824376Cc7D "[]" true 0x77B35947d508012589a91CA4c9d168824376Cc7D`

See more about cast calldata [here](https://book.getfoundry.sh/reference/cast/cast-calldata).

## Disclaimer
This codebase is provided on an "as is" and "as available" basis.

We do not give any warranties and will not be liable for any loss incurred through any use of this codebase.

## License
This code is copyright Transient Labs, Inc 2026 and is licensed under the MIT license.
