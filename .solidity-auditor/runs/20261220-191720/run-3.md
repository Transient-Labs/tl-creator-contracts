# Run 3 — solidity-auditor

<!--RUN pass=3 of=3 stamp=20261220-191720 sha=f6e25e7 agents=12/12-->

Pass 3 of 3 · 2026-12-20 · `f6e25e7` · 12/12 agents returned.

## Findings

<!--F key=trace|addverifiedstory|signature-not-bound-to-submitter conf=75 kind=FINDING agents=5-->

[75] **A copied chip signature credits the wrong agent in addVerifiedStory**

`TRACE.addVerifiedStory` · Confidence: 75

**Description**
Any registered agent copies a pending chip signature and submits it first, so the Story event names that agent and the real agent's batch reverts.

**Fix**

```diff
-        bytes32 verifiedStoryHash = _hashVerifiedStory(address(this), tokenId, story);
+        bytes32 verifiedStoryHash = _hashVerifiedStory(address(this), msg.sender, tokenId, story);
 ...
-    function _hashVerifiedStory(address nftContract, uint256 tokenId, string memory story)
+    function _hashVerifiedStory(address nftContract, address agent, uint256 tokenId, string memory story)
 ...
-                // keccak256("VerifiedStory(address nftContract,uint256 tokenId,string story)"),
-                0x76b12200216600191228eb643bc7cba6e319d03951a863e3306595415759682b,
-                nftContract,
+                keccak256("VerifiedStory(address nftContract,address agent,uint256 tokenId,string story)"),
+                nftContract,
+                agent,
                 tokenId,
                 keccak256(bytes(story))
```

<!--/F-->

<!--F key=erc7160tl|addtokenuris|shared-log-exhaustion conf=75 kind=FINDING agents=7-->

[75] **Consecutive-id addTokenUris calls fill the shared log for good**

`ERC7160TL.addTokenUris` · Confidence: 75

**Description**
When the owner or a mint contract sends 1000 consecutive-id addTokenUris batches, the shared log is full and every later range or collection-wide add reverts.

**Fix (Option A — allow-and-handle)**:

```diff
-        if (isRange) {
+        // shared log full -> fall through to own entries; baseUri/i names the same files as the range path
+        if (isRange && _sharedEntries.length < MAX_SHARED_URIS) {
             _pushSharedEntry(SCOPE_RANGE, false, baseUri, first, last);
             emit BatchMetadataUpdate(first, last);
             return;
         }
```

**Fix (Option B — restrict)**:

```diff
+    uint256 public constant MAX_RANGE_URIS = 500; // RANGE entries may use at most this many shared slots
+    uint256 private _rangeEntries;
 ...
-        if (isRange) {
+        if (isRange && _rangeEntries < MAX_RANGE_URIS) {
+            ++_rangeEntries;
             _pushSharedEntry(SCOPE_RANGE, false, baseUri, first, last);
```

<!--/F-->

<!--F key=erc721tl|withdrawerc20|unsafe-erc20-transfer conf=75 kind=FINDING agents=8-->

[75] **withdrawERC20 reverts for tokens that return no value**

`ERC721TL.withdrawERC20` · Confidence: 75

**Description**
The owner cannot withdraw USDT from ERC721TL, because withdrawERC20 decodes a missing bool and ignores a false one.

**Fix**

```diff
+import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
 ...
     function withdrawERC20(address currency, uint256 amount, address recipient) external onlyRoleOrOwner(ADMIN_ROLE) {
-        // slither-disable-next-line unchecked-transfer
-        IERC20(currency).transfer(recipient, amount);
+        SafeERC20.safeTransfer(IERC20(currency), recipient, amount);
     }
```

<!--/F-->

<!--F key=erc1155tl|withdrawerc20|unsafe-erc20-transfer conf=75 kind=FINDING agents=8-->

[75] **withdrawERC20 reverts for tokens that return no value**

`ERC1155TL.withdrawERC20` · Confidence: 75

**Description**
The owner cannot withdraw USDT from ERC1155TL, because withdrawERC20 decodes a missing bool and ignores a false one.

**Fix**

```diff
+import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
 ...
     function withdrawERC20(address currency, uint256 amount, address recipient) external onlyRoleOrOwner(ADMIN_ROLE) {
-        // slither-disable-next-line unchecked-transfer
-        IERC20(currency).transfer(recipient, amount);
+        SafeERC20.safeTransfer(IERC20(currency), recipient, amount);
     }
```

<!--/F-->

<!--F key=erc7160tl|withdrawerc20|unsafe-erc20-transfer conf=75 kind=FINDING agents=8-->

[75] **withdrawERC20 reverts for tokens that return no value**

`ERC7160TL.withdrawERC20` · Confidence: 75

**Description**
The owner cannot withdraw USDT from ERC7160TL, because withdrawERC20 decodes a missing bool and ignores a false one.

**Fix**

```diff
+import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
 ...
     function withdrawERC20(address currency, uint256 amount, address recipient) external onlyRoleOrOwner(ADMIN_ROLE) {
-        // slither-disable-next-line unchecked-transfer
-        IERC20(currency).transfer(recipient, amount);
+        SafeERC20.safeTransfer(IERC20(currency), recipient, amount);
     }
```

<!--/F-->

<!--F key=trace|withdrawerc20|unsafe-erc20-transfer conf=75 kind=FINDING agents=8-->

[75] **withdrawERC20 reverts for tokens that return no value**

`TRACE.withdrawERC20` · Confidence: 75

**Description**
The owner cannot withdraw USDT from TRACE, because withdrawERC20 decodes a missing bool and ignores a false one.

**Fix**

```diff
+import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
 ...
     function withdrawERC20(address currency, uint256 amount, address recipient) external onlyRoleOrOwner(ADMIN_ROLE) {
-        // slither-disable-next-line unchecked-transfer
-        IERC20(currency).transfer(recipient, amount);
+        SafeERC20.safeTransfer(IERC20(currency), recipient, amount);
     }
```

<!--/F-->

<!--F key=erc1155tl|setapprovedmintcontracts|revoked-admin-keeps-mint-role conf=75 kind=FINDING agents=10-->

[75] **An admin keeps the mint role after the owner removes it**

`ERC1155TL.setApprovedMintContracts` · Confidence: 75

**Description**
An admin grants itself APPROVED_MINT_CONTRACT, so after the owner removes its ADMIN_ROLE, it still mints more editions of every unlocked token.

**Fix (Option A — restrict)**:

```diff
-    function setApprovedMintContracts(address[] calldata minters, bool status) external onlyRoleOrOwner(ADMIN_ROLE) {
+    function setApprovedMintContracts(address[] calldata minters, bool status) external onlyOwner {
```

**Fix (Option B — validate)**:

```diff
     function setApprovedMintContracts(address[] calldata minters, bool status) external onlyRoleOrOwner(ADMIN_ROLE) {
+        for (uint256 i = 0; i < minters.length; ++i) {
+            if (minters[i] == msg.sender || minters[i].code.length == 0) revert InvalidMintContract();
+        }
```

<!--/F-->

<!--F key=erc721tl|setapprovedmintcontracts|revoked-admin-keeps-mint-role conf=75 kind=FINDING agents=10-->

[75] **An admin keeps the mint role after the owner removes it**

`ERC721TL.setApprovedMintContracts` · Confidence: 75

**Description**
An admin grants itself APPROVED_MINT_CONTRACT, so after the owner removes its ADMIN_ROLE, it still mints new tokens with any uri until supply is locked.

**Fix (Option A — restrict)**:

```diff
-    function setApprovedMintContracts(address[] calldata minters, bool status) external onlyRoleOrOwner(ADMIN_ROLE) {
+    function setApprovedMintContracts(address[] calldata minters, bool status) external onlyOwner {
```

**Fix (Option B — validate)**:

```diff
     function setApprovedMintContracts(address[] calldata minters, bool status) external onlyRoleOrOwner(ADMIN_ROLE) {
+        for (uint256 i = 0; i < minters.length; ++i) {
+            if (minters[i] == msg.sender || minters[i].code.length == 0) revert InvalidMintContract();
+        }
```

<!--/F-->

<!--F key=erc7160tl|setapprovedmintcontracts|revoked-admin-keeps-mint-role conf=75 kind=FINDING agents=10-->

[75] **An admin keeps the mint role after the owner removes it**

`ERC7160TL.setApprovedMintContracts` · Confidence: 75

**Description**
An admin grants itself APPROVED_MINT_CONTRACT, so after the owner removes its ADMIN_ROLE, it still mints tokens and adds metadata that every unpinned token shows.

**Fix (Option A — restrict)**:

```diff
-    function setApprovedMintContracts(address[] calldata minters, bool status) external onlyRoleOrOwner(ADMIN_ROLE) {
+    function setApprovedMintContracts(address[] calldata minters, bool status) external onlyOwner {
```

**Fix (Option B — validate)**:

```diff
     function setApprovedMintContracts(address[] calldata minters, bool status) external onlyRoleOrOwner(ADMIN_ROLE) {
+        for (uint256 i = 0; i < minters.length; ++i) {
+            if (minters[i] == msg.sender || minters[i].code.length == 0) revert InvalidMintContract();
+        }
```

<!--/F-->

<!--F key=trace|setapprovedmintcontracts|revoked-admin-keeps-mint-role conf=75 kind=FINDING agents=10-->

[75] **An admin keeps the mint role after the owner removes it**

`TRACE.setApprovedMintContracts` · Confidence: 75

**Description**
An admin grants itself APPROVED_MINT_CONTRACT, so after the owner removes its ADMIN_ROLE, it still mints TRACE tokens with no supply limit.

**Fix (Option A — restrict)**:

```diff
-    function setApprovedMintContracts(address[] calldata minters, bool status) external onlyRoleOrOwner(ADMIN_ROLE) {
+    function setApprovedMintContracts(address[] calldata minters, bool status) external onlyOwner {
```

**Fix (Option B — validate)**:

```diff
     function setApprovedMintContracts(address[] calldata minters, bool status) external onlyRoleOrOwner(ADMIN_ROLE) {
+        for (uint256 i = 0; i < minters.length; ++i) {
+            if (minters[i] == msg.sender || minters[i].code.length == 0) revert InvalidMintContract();
+        }
```

<!--/F-->

## Leads

<!--F key=erc7160tl|-pushsharedentry|shared-log-exhaustion kind=LEAD agents=7-->

- **An approved mint contract can fill the shared log in one call** — `ERC7160TL._pushSharedEntry` — Code smells: one append-only cap of 1000 for the whole collection, no remove path, `_checkMetadataAdder` lets APPROVED_MINT_CONTRACT reach `_pushSharedEntry` — An approved mint contract can call addTokenUris(string[]) with 1000 uris and fill the shared log in one call. We did not prove that a mint contract is less trusted than an admin.

<!--/F-->

<!--F key=erc7160tl|-checkmetadataadder|mint-role-metadata-write kind=LEAD agents=10-->

- **A mint contract can change the shown uri of every unpinned token** — `ERC7160TL._checkMetadataAdder` — Code smells: APPROVED_MINT_CONTRACT can call all three addTokenUris overloads and addCollectionUri, while in ERC721TL the role can only call externalMint; a new ALL entry floats to the top when floatWhenUnpinned is set — An approved mint contract can add an ALL entry that becomes the tokenURI of every unpinned token. We did not find a mint contract that gives this path to an attacker.

<!--/F-->

<!--F key=trace|-addverifiedstory|replay-key-missing-owner kind=LEAD agents=7-->

- **A replacement chip cannot reuse a story text** — `TRACE._addVerifiedStory` — Code smells: `_verifiedStoryHashUsed` keys on (contract, tokenId, story) only, with no signer or owner field — The replay key ignores the token owner, so after transferToken moves a token to a new chip, that chip cannot sign a story text that an earlier chip used. We did not find a loss beyond the blocked text.

<!--/F-->

<!--F key=trace|-addverifiedstory|signature-no-expiry kind=LEAD agents=7-->

- **A chip signature never expires** — `TRACE._addVerifiedStory` — Code smells: the VerifiedStory struct has no deadline and no nonce — A holder of an unused chip signature can record the story at any later time. We did not show a case where a late record harms the owner.

<!--/F-->

<!--F key=standardrenderingcontract|initialize|unprotected-initializer kind=LEAD agents=7-->

- **An attacker can initialize a new renderer clone first** — `StandardRenderingContract.initialize` — Code smells: `initialize` is public with no caller check, no setter for `_baseUri` after init, no factory in the repo that clones and initializes in one transaction — An attacker who initializes a new clone first sets a base uri that nobody can change. The victim's own initialize reverts, and we did not confirm a deploy flow that wires the clone after that revert.

<!--/F-->

<!--F key=editionrenderingcontract|initialize|unprotected-initializer kind=LEAD agents=7-->

- **An attacker can initialize a new edition renderer clone first** — `EditionRenderingContract.initialize` — Code smells: `initialize` is public with no caller check, no setter for `_uri` after init — An attacker who initializes a new clone first sets a uri that nobody can change. The victim's own initialize reverts, and we did not confirm a deploy flow that wires the clone after that revert.

<!--/F-->

<!--F key=genartrenderingcontract|initialize|unprotected-initializer kind=LEAD agents=7-->

- **An attacker can initialize a new GenArt renderer clone first** — `GenArtRenderingContract.initialize` — Code smells: `initialize` is public with no caller check, `__GenArtRenderingContract_init` accepts any contract with code as `initNftContract`, `_isApprovedSender` trusts that contract's `owner()` and `hasRole` — An attacker who initializes a new clone first points it at the attacker's own NFT contract and controls every setter. The creator's initialize reverts, so we found only a forced redeploy.

<!--/F-->

<!--F key=erc721tl|addstory|missing-existence-check kind=LEAD agents=8-->

- **addStory sends a zero vault to the delegation registry** — `ERC721TL.addStory` — Code smells: no `_exists` check, `_ownerOf` returns address(0) for a burned token, safety depends on the external registry — For a burned token, addStory asks the registry about a zero vault, so a registry that accepts a zero vault lets any caller emit stories for it. We did not read the registry code.

<!--/F-->

<!--F key=erc7160tl|addstory|missing-existence-check kind=LEAD agents=8-->

- **ERC7160TL addStory sends a zero vault to the delegation registry** — `ERC7160TL.addStory` — Code smells: no `_requireExists`, unlike `pinTokenURI`, `unpinTokenURI` and `addCreatorStory` in the same contract; `_ownerOf` returns address(0) for a burned or unminted token — For a burned or unminted token, addStory asks the registry about a zero vault, so a registry that accepts a zero vault lets any caller emit stories for it. We did not read the registry code.

<!--/F-->

<!--F key=erc7160tl|addtokenuris|own-uri-exhaustion kind=LEAD agents=7-->

- **A mint contract can fill the own uri list of any token** — `ERC7160TL.addTokenUris` — Code smells: `addTokenUris(uint256,string[])` accepts APPROVED_MINT_CONTRACT through `_checkMetadataAdder`, own entries cannot be removed, MAX_TOKEN_URIS = 1000 — An approved mint contract can push 1000 own entries to one token, so nobody can add another own entry to that token. We did not find a mint contract that passes caller input to this call.

<!--/F-->

<!--F key=genartrenderingcontract|-totalminted|refresh-range-skips-top-ids kind=LEAD agents=6-->

- **The GenArt refresh skips the highest token ids on a 4.1.2 collection** — `GenArtRenderingContract._totalMinted` — Code smells: the `catch` branch returns `nft.totalSupply()`, which is `_counter - _burnCounter` on a 4.1.2 ERC721TL; the NatSpec accepts this fallback (#69) — When the NFT has no totalMinted, the renderer emits BatchMetadataUpdate only up to totalSupply, so each burned token leaves one of the highest ids without a refresh event. Only events are affected.

<!--/F-->
