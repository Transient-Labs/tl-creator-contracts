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
Our implementation of [ERC-7160](https://eips.ethereum.org/EIPS/eip-7160). This brings multiple pieces of metadata to NFTs and allows token holders to pin or unpin metadata as they please. Only the contract owner/admin (or approved mint contracts) can add metadata.

As of 4.2.0 there is a single ERC-7160 contract (ERC7160TLEditions was removed). A token's uri list is its mint uri (index 0), followed by every uri added for it, in the order they were added:
- `addTokenUris(uint256[] tokenIds, string baseUri)` is the 4.1.2 function and naming: the token at position i in `tokenIds` gets baseUri/i.
- `addTokenUrisToRange(fromTokenId, toTokenId, baseUri)` does the same for a range of token ids: `fromTokenId` gets baseUri/0, the next token baseUri/1, and so on.
- `addUriToRange(fromTokenId, toTokenId, uri)` gives every token in the range the same uri. Tokens minted later don't get it.
- `addTokenUris` stores one slot per token. The range functions store one entry for the whole range, so their cost does not grow with the number of tokens. A contract can have at most 365 ranges, since holders pay to scan them when pinning; past that the range functions revert and `addTokenUris` still works.
- `updateTokenUri(tokenId, index, newUri)` updates any uri, including the mint uri (index 0), for that token only. `newUri` is used as-is.
- `updateSharedUri(tokenId, index, newUri)` updates an added uri for every token the same add call covered. For the two folder functions, `newUri` is the new base uri and tokens keep their folder index. Tokens already changed with `updateTokenUri` keep their own version.
- `getTokenUriInfo(tokenId, index)` returns how a uri was added, the range of tokens that share it, and whether the token has its own version. A uri is shared when its source is `SharedRange` and `isUpdated` is false. `getUriRanges()` returns every range.
- Everything is append-only, so indices never shift and pins always point at the same entry. A token can have at most 1000 uris from `addTokenUris`.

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

## Interfaces (ERC-165)
As of 4.2.0, new capabilities get their own small ERC-165 interfaces instead of extending `IERC721TL`:
- `IERC721TL` (`src/erc-721/IERC721TL.sol`, `0xd294c531`) is frozen and must not change. ERC721TL and ERC7160TL keep reporting it.
- `IERC721TLSupply` (`src/erc-721/IERC721TLSupply.sol`, `0x62b7a7e8`): `totalSupply`, `totalMinted`, `totalBurned`. Reported by ERC721TL, ERC7160TL and TRACE.
- `IMutableMetadata` (`src/interfaces/IMutableMetadata.sol`, `0x34081aa0`) gains `lockRenderingContract`, `renderingContractLocked`, the `RenderingContractLocked` event and the `RenderingContractIsLocked` error. ERC721TL reports the new id and the previous id `0xa5edeaad`, since it still implements everything in the previous version. Locking only freezes which rendering contract is used, not the renderer's own settings or `updateTokenUri`.
- `IERC7160TL` (`src/erc-721/multi-metadata/IERC7160TL.sol`, `0x87417a63`): the TL-specific ERC-7160 functions (`addTokenUris`, `addTokenUrisToRange`, `addUriToRange`, `updateTokenUri`, `updateSharedUri`, `setUnpinnedFloatState`), the `getTokenUriInfo` / `getUriRanges` lookups, and the `MAX_TOKEN_URIS` / `MAX_URI_RANGES` getters. Reported by ERC7160TL only. The standard `IERC7160` (`0x06e1bc5b`) is unchanged.

## Proxy Deployments
We use immutable [ERC-1167](https://eips.ethereum.org/EIPS/eip-1167) proxies for creators to deploy contracts in a cheap and immutable way. Non-upgradeable [ERC-1967](https://eips.ethereum.org/EIPS/eip-1967) proxies can also be used. These contracts are not meant to be upgraded as changes may not be upgrade friendly (i.e. storage layout may break between versions).

## Running Tests
1. Install [foundry](getfoundry.sh)
2. Run `make install` or `make update`
3. Run `make test-*`

Compiler settings are in `foundry.toml`: solc 0.8.30 with the optimizer on and `optimizer_runs = 2000` for every contract except ERC7160TL, which is compiled at 800 runs (via `compilation_restrictions`) to stay under the 24,576-byte EIP-170 limit. Verify ERC7160TL deployments with 800 runs and everything else with 2000.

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
