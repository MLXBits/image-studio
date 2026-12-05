# Keychain: give the DMG and Debug builds the entitlement

Decided 2026-12-04, before HIG batch B12. One PR.

## Why

Since `299dcaf` (June 6, 2026), `KeychainHelper` saves to the data-protection
Keychain. On macOS that Keychain needs `com.apple.application-identifier` or a
`keychain-access-groups` entitlement. Only a provisioning profile can grant
either one. Without one, `SecItemAdd` fails with −34018
(`errSecMissingEntitlement`). `AppSettings` ignores the status, so the HF token
and the OpenAI API key work until the user quits and are gone at the next
launch. No error shows.

What the code shows:

- A probe signed ad-hoc, with Apple Development and with Developer ID got
  −34018 every time.
- The v0.20.1 DMG has no `embedded.provisionprofile`. Its entitlements are
  sandbox off, user-selected files and network client. Every DMG since v0.5.0
  (July 3) is affected.
- The App Store build is not affected. Its CI log shows
  `com.apple.application-identifier`, which comes from its profile.
- Local Debug builds (ad-hoc) and local App Store-scheme runs (Apple
  Development, no profile) are affected.

## Goals

- DMG releases and the owner's Debug builds save both secrets, and the secrets
  are still there after a relaunch.
- A failed save says so in Settings, in every build.
- A release fails in CI if the app comes out without the entitlement.

## Non-goals

- **Moving away from the data-protection Keychain.** It stays the one store.
- **Recovering lost secrets.** They were never saved. DMG users enter them once
  after the update, and the release notes say so.

## Anti-goals

- A fallback that tries the data-protection Keychain, gets −34018 and retries
  in the login Keychain. That would fail on every DMG save by design. The user
  rejected it as a workaround.
- Breaking the build or launch for a contributor who has no
  `Config/Local.xcconfig`.

## Approaches considered

1. **A login-Keychain fallback on −34018.** Rejected: see Anti-goals.
2. **Choose the store per flavor at compile time** (login Keychain for the
   DMG). Rejected: two stores to keep, and the file-based Keychain is the one
   Apple is moving away from.
3. **Give every build the entitlement through a profile.** Picked. The App
   Store workflow already does this, so the DMG copies its pattern.

## Done already (by the owner, 2026-12-04)

- An explicit App ID `com.mlxbits.image-studio` with no capabilities.
- A Developer ID provisioning profile, "MLXBits Image Studio DMG". It uses the
  certificate that signed v0.20.1 (expires Sep 2031) and itself expires in 2044.
  It grants `com.apple.application-identifier`. It is stored as the repo secret
  `DEVID_PROFILE_BASE64`.
- This Mac is registered as a device. Automatic signing created "Mac Team
  Provisioning Profile: com.mlxbits.image-studio". A spike build with a team
  and a `keychain-access-groups` entitlement came out with the profile,
  `com.apple.application-identifier` and the access group.

## Design

### 1. Release (DMG): `release.yml`

- A step installs the profile from `DEVID_PROFILE_BASE64`. It copies the App
  Store workflow's "Install provisioning profile" step and exports
  `PROFILE_NAME`.
- The archive step adds `PROVISIONING_PROFILE_SPECIFIER="$PROFILE_NAME"`.
- The export options add `provisioningProfiles`, mapping
  `com.mlxbits.image-studio` to `$PROFILE_NAME`, as the App Store export does.
- A check after the export fails the release if the exported app's entitlements
  lack `com.apple.application-identifier`.
- `Resources/MLXBits_Image_Studio.entitlements` does not change. The profile
  alone makes Xcode add the identifier, as it does for the App Store build. The
  builder confirms this with a local Developer ID archive before the PR.

### 2. Debug: sign with the team from `Config/Local.xcconfig`

- A new `Config/Debug.xcconfig` holds `#include? "Local.xcconfig"`. It is set
  as the project-level config file for `Debug` in `project.yml`, the way
  `Config/AppStore.xcconfig` is set for the App Store pair.
- A new `Resources/MLXBits_Image_Studio_Dev.entitlements` is the DMG
  entitlements plus `keychain-access-groups` =
  `$(AppIdentifierPrefix)com.mlxbits.image-studio`. Automatic signing creates a
  development profile only when an entitlement needs one.
- The Dev entitlements and automatic signing are **opt-in**:
  `MLX_KEYCHAIN_PROFILE = YES` in `Local.xcconfig`. The final review changed
  this from "whenever a team is set": the App IDs belong to the MLXBits team, so
  another team can't get a profile for them, and an outside contributor who set
  their own team would have been unable to build. The switch picks the
  entitlements file through a build-setting expression in `project.yml`.
- With the switch off, both Debug configurations build as they did before:
  - `Debug` is ad-hoc without a team, and Apple Development with one. A build
    with a team and no switch needs no profile (`PROVISIONING_PROFILE_REQUIRED=NO`).
  - `Debug-AppStore` uses Manual signing with Apple Development.
  - Settings says secrets aren't saved.
- With the switch on, `Debug-AppStore` uses Automatic signing and a new
  `MLXBits_Image_Studio_AppStore_Dev.entitlements` (the App Store file plus the
  access group), so local App Store-scheme runs save secrets too.
  `Release-AppStore` doesn't change. *(My call: the same bug, one more file.)*
- The switch on with no team fails the build with "requires a development
  team". It can't produce an ad-hoc app that claims an access group.
- CI doesn't change. Its test and compile jobs pass `CODE_SIGNING_ALLOWED=NO`
  and have no team.

### 3. A failed save shows in Settings

- `AppSettings` keeps the status of the last save for each secret (`hfToken`,
  `openAIAPIKey`), as returned by `KeychainHelper.set`.
- A pure mapping turns a status into a message, or nil on success:
  - −34018: "Not saved: this build can't use the Keychain. It works until you
    quit."
  - Anything else: "Not saved to the Keychain (error N)."
- Each field's caption shows that message in place of "Stored in the system
  Keychain.". The two fields are the HF token in Settings ▸ Advanced and the
  API key in the prompt-LLM settings. The message uses `.orange` styling
  (HIG-W8 semantic colour) and an icon, so colour is not the only signal.
- Clearing a field (an empty save) always succeeds and clears the message.
- New strings go in `Resources/Localizable.xcstrings`.

### 4. Docs

- `AGENTS.md` ("Secrets go through…"): the data-protection Keychain needs a
  profile. Debug builds get one only with the MLXBits team and
  `MLX_KEYCHAIN_PROFILE = YES` in `Config/Local.xcconfig`. The first such build
  needs Xcode, or `xcodebuild -allowProvisioningUpdates`, so the profile gets
  created. Once the profile exists, command-line builds find
  it without that flag. If a build fails with "No profiles for
  'com.mlxbits.image-studio'" (the yearly renewal), run one build with
  `-allowProvisioningUpdates`. A worktree has no `Local.xcconfig` (it is
  gitignored), so its builds come out ad-hoc and can't save secrets until the
  file is copied in.
- `DEVELOPMENT.md`: the `Local.xcconfig` paragraph now covers Debug builds too.
- `KeychainHelper`'s doc comment states the entitlement requirement.
- Replace the real Team ID in
  `docs/plans/2026-10-04-app-store-m1-m2-runtime-and-build-structure.md`
  (about line 1703) with the placeholder from `Local.xcconfig.example`. It
  stays in git history. *(My call: AGENTS.md says never to commit it.)*

## Constraints

- Never echo or commit the Team ID. Read it from `Config/Local.xcconfig` only by
  reference.
- Lint gate before every commit. Run `xcodegen generate` after the `project.yml`
  change, and don't commit the scheme rewrites.
- Swift Testing, pure logic only.

## Builder checks

- A plain `xcodebuild … -configuration Debug build` with
  `MLX_KEYCHAIN_PROFILE = YES` and no `-allowProvisioningUpdates` signs with the
  development profile. The built
  app has `embedded.provisionprofile` and `com.apple.application-identifier`.
- The same build with `DEVELOPMENT_TEAM= MLX_KEYCHAIN_PROFILE=NO` on the
  command line comes out ad-hoc with the plain entitlements file. That's what a
  contributor without `Local.xcconfig` gets. (With the switch left on, blanking
  only the team fails the build.)
- With `MLX_KEYCHAIN_PROFILE=NO` and a team, it signs with Apple Development
  and no profile. That's what a contributor with their own team gets.

## Hand checks for the owner

1. Build Debug in Xcode. Paste an API key and an HF token, then quit and
   relaunch. Both are still there.
2. Do the same with the App Store scheme.
3. Read the local Developer ID archive's entitlements, which the builder
   reports. They include `com.apple.application-identifier`.
4. After the next release, install the DMG and repeat check 1.

## Left to the builder

- The exact build-setting expression for the switch-dependent entitlements file.
- Where the status lives in `AppSettings`, and the test seam for it.
