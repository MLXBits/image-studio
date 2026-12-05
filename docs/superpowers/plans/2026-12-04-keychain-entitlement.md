# Keychain entitlement Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** DMG releases and team-signed Debug builds save the HF token and the
OpenAI API key across relaunches, and a failed save says so in Settings.

**Architecture:** Every build that should save secrets gets a provisioning
profile, so its signature carries `com.apple.application-identifier`. The DMG
gets the Developer ID profile in `release.yml`. Debug builds get a development
profile through automatic signing when `Config/Local.xcconfig` supplies the
MLXBits team and the opt-in `MLX_KEYCHAIN_PROFILE = YES`.
`AppSettings` keeps each save's status, and Settings shows a warning when the
save failed.

**Tech Stack:** Swift 6, SwiftUI, Security framework, XcodeGen, xcconfig, GitHub
Actions.

**Spec:** `docs/superpowers/specs/2026-12-04-keychain-entitlement-design.md`

## Global Constraints

- Never echo or commit the Team ID. Read it from `Config/Local.xcconfig` with
  `sed -n 's/^DEVELOPMENT_TEAM *= *//p'`, and redact it in any output you show.
- Lint gate before every commit:
  `swiftformat --lint --config .swiftformat .` and
  `swiftlint lint --config .swiftlint.yml --baseline .swiftlint-baseline.json --strict`.
- After a `project.yml` change, run `xcodegen generate`. Commit the `.pbxproj`
  and leave the scheme rewrites out (`git checkout -- "*.xcscheme"`).
- New user-facing strings go in `Resources/Localizable.xcstrings`. Run
  `scripts/sync-strings.sh` after a command-line build.
- Tests are Swift Testing and pure logic only. No test may call
  `KeychainHelper.set` or `get`: hosted tests now run team-signed and would
  write the owner's real items.
- A built app in the scratchpad is unregistered with `lsregister -u` and then
  deleted. Never launch, quit or relaunch the owner's running app.
- The PR title says DMG users must re-enter their secrets once. Release notes
  are built from commit subjects.

## Review Focus

1. **A contributor without `Local.xcconfig`:** Debug must still build and
   launch, ad-hoc and with the plain entitlements file. Covered by Task 2,
   Step 5.
2. **Clearing a field after a failed save:** the warning goes away, because an
   empty save returns `errSecSuccess`. Covered by Task 1's mapping test and the
   wiring in Step 4.
3. **The DMG export dropping the profile:** archive and export both have to name
   it. Covered by Task 3's local export check and the new CI check.
4. **The Debug-AppStore access group:** it must be its own app identifier
   (`…image-studio.appstore`), not the DMG's. The `$(PRODUCT_BUNDLE_IDENTIFIER)`
   in Task 2's entitlements files makes sure of that. Checked in Task 2, Step 6.
5. **The yearly renewal of the development profile:** a plain command-line build
   fails with "No profiles for". Documented in Task 4. It can't be tested.

---

### Task 1: Show a failed save in Settings

**Files:**
- Create: `Utilities/KeychainSaveProblem.swift`
- Create: `Tests/KeychainSaveProblemTests.swift`
- Modify: `Stores/AppSettings.swift:265-267` (`hfToken`), `:513-516`
  (`openAIAPIKey`)
- Modify: `Views/Settings/SettingsView.swift:317-325` (the HF caption)
- Modify: `Views/Settings/PromptLLMSettingsView.swift:161-162` (the API key caption)
- Modify: `Resources/Localizable.xcstrings`

**Interfaces:**
- Produces: `enum KeychainSaveProblem: Equatable { case missingEntitlement; case failed(OSStatus) }`
  with `init?(status: OSStatus)` and `var message: LocalizedStringResource`.
  `AppSettings.hfTokenSaveProblem` and `AppSettings.openAIAPIKeySaveProblem`,
  both `private(set) var … : KeychainSaveProblem?`.

- [ ] **Step 1: Write the failing tests**

```swift
import Security
@testable import MLXBits_Image_Studio
import Testing

struct KeychainSaveProblemTests {
    @Test func aSuccessfulSaveIsNoProblem() {
        #expect(KeychainSaveProblem(status: errSecSuccess) == nil)
    }

    /// −34018: the build's signature has no Keychain access group.
    @Test func aMissingEntitlementIsNamed() {
        #expect(KeychainSaveProblem(status: errSecMissingEntitlement) == .missingEntitlement)
    }

    @Test func anyOtherErrorKeepsItsStatus() {
        #expect(KeychainSaveProblem(status: errSecInteractionNotAllowed) == .failed(errSecInteractionNotAllowed))
    }
}
```

- [ ] **Step 2: Run the tests to make sure they fail**

Run: `xcodebuild -project "MLXBits Image Studio.xcodeproj" -scheme "MLXBits Image Studio" test -only-testing:"MLXBits Image StudioTests/KeychainSaveProblemTests"`
Expected: a build failure, "cannot find 'KeychainSaveProblem' in scope". Run
`xcodegen generate` first, because the test file is new.

- [ ] **Step 3: Implement `KeychainSaveProblem` in `Utilities/KeychainSaveProblem.swift`**

The messages are exact copy from the spec:
- `.missingEntitlement`: "Not saved: this build can't use the Keychain. It works until you quit."
- `.failed(status)`: "Not saved to the Keychain (error \(status))." Interpolate
  the status as an `Int`.

Each one gets a `comment:`. Run `xcodegen generate` (it's a new file).

- [ ] **Step 4: Wire it into `AppSettings` and both captions**

- In each `didSet`, wrap the existing write:
  `hfTokenSaveProblem = KeychainSaveProblem(status: KeychainHelper.set(hfToken, key: "hf_token"))`,
  and the same for `openAIAPIKey`. Declare the two properties next to their
  secrets, so `type_contents_order` is satisfied.
- Add a small `KeychainSaveWarning` view next to the views that use it. Make it
  `fileprivate` in one file, or `Views/Settings/KeychainSaveWarning.swift` if
  both files use it. It shows
  `Label { Text(problem.message) } icon: { Image(systemName: "exclamationmark.triangle.fill") }`
  in `.caption` with `.foregroundStyle(.orange)`.
- HF caption: with a problem, show the warning line, then the caption without
  its "Stored in the system Keychain." sentence: "Required for gated and private
  models (e.g. Flux.1 Pro). Create one at" and the link. Without a problem,
  show the current text unchanged.
- API key caption: with a problem, show the warning, then "Leave blank for LM
  Studio.". Without one, show the current text.

- [ ] **Step 5: Run the tests to make sure they pass**

Run the Step 2 command.
Expected: `** TEST SUCCEEDED **`, with 3 tests passing.

- [ ] **Step 6: Lint, sync strings, commit**

Run the lint gate, then `scripts/sync-strings.sh`. Check that the catalog holds
the four new strings: two messages and two shortened captions.

```bash
git add Utilities/KeychainSaveProblem.swift Tests/KeychainSaveProblemTests.swift Stores/AppSettings.swift \
  Views/Settings Resources/Localizable.xcstrings "MLXBits Image Studio.xcodeproj/project.pbxproj"
git commit -m "Settings: say when a Keychain save fails instead of claiming it was stored"
```

### Task 2: Team-signed Debug builds with the Keychain entitlement

**Files:**
- Create: `Config/Debug.xcconfig`
- Create: `Resources/MLXBits_Image_Studio_Dev.entitlements`
- Create: `Resources/MLXBits_Image_Studio_AppStore_Dev.entitlements`
- Modify: `project.yml:19-21` (`configFiles`), `:44-53` (the comment on the
  team setting), `:165-174` (`Debug-AppStore`), the target's `configs`
  (`Debug`)
- Modify: `Config/AppStore.xcconfig`, `Config/Local.xcconfig.example` (comments
  only)

**Interfaces:**
- Consumes: nothing from Task 1.
- Produces: a Debug build that has `embedded.provisionprofile` when
  `MLX_KEYCHAIN_PROFILE = YES` and a team are set, which Task 4's docs describe.

- [ ] **Step 1: Write the config files**

- `Config/Debug.xcconfig`: a comment, then `#include? "Local.xcconfig"`.
- The `_Dev` entitlements files: copy the plain DMG file and the App Store file,
  and add `keychain-access-groups` =
  `[$(AppIdentifierPrefix)$(PRODUCT_BUNDLE_IDENTIFIER)]` to each.

- [ ] **Step 2: Wire `project.yml`**

- `configFiles`: `Debug: Config/Debug.xcconfig`.
- The target's `configs` → `Debug`. The final review made this opt-in: the App
  IDs belong to the MLXBits team, so keying it on any team broke contributors
  who set their own.
  ```yaml
  CODE_SIGN_ENTITLEMENTS: $(MLX_DEBUG_ENTITLEMENTS_$(MLX_KEYCHAIN_PROFILE:default=NO))
  MLX_DEBUG_ENTITLEMENTS_NO: Resources/MLXBits_Image_Studio.entitlements
  MLX_DEBUG_ENTITLEMENTS_YES: Resources/MLXBits_Image_Studio_Dev.entitlements
  ```
- `Debug-AppStore`: key `CODE_SIGN_ENTITLEMENTS` (AppStore or AppStore_Dev) and
  `CODE_SIGN_STYLE` (Manual or Automatic) on the same switch, and keep
  `CODE_SIGN_IDENTITY: Apple Development`. With the switch off it builds exactly
  as before, for any team.
- Correct the comment above `Release: DEVELOPMENT_TEAM`: Debug now signs with
  the team when `Local.xcconfig` exists.
- Run `xcodegen generate`, and discard the scheme rewrites.

- [ ] **Step 3: Resolve the settings both ways**

```bash
P=(-project "MLXBits Image Studio.xcodeproj" -scheme "MLXBits Image Studio" -configuration Debug -showBuildSettings)
xcodebuild "${P[@]}" MLX_KEYCHAIN_PROFILE=YES | rg " CODE_SIGN_ENTITLEMENTS"
xcodebuild "${P[@]}" MLX_KEYCHAIN_PROFILE=NO | rg " CODE_SIGN_ENTITLEMENTS"
```
Expected: the first prints `…_Dev.entitlements` and the second prints
`Resources/MLXBits_Image_Studio.entitlements`.

- [ ] **Step 4: Build plainly with the team, using a scratch derived-data path and no `-allowProvisioningUpdates`**

```bash
S=/private/tmp/claude-501/s/375276139708/scratchpad/kc-dbg
xcodebuild -project "MLXBits Image Studio.xcodeproj" -scheme "MLXBits Image Studio" -configuration Debug \
  -derivedDataPath $S/dd BUNDLE_PYTHON_RUNTIME=NO MLX_KEYCHAIN_PROFILE=YES build 2>&1 | rg "error:|\*\* BUILD"
```
Expected: `** BUILD SUCCEEDED **`. The app has `Contents/embedded.provisionprofile`,
and `codesign -d --entitlements - --xml` lists `com.apple.application-identifier`
and `keychain-access-groups`, with the team redacted in what you show.

- [ ] **Step 5: Build with the team blanked**

Run the Step 4 command with `DEVELOPMENT_TEAM= MLX_KEYCHAIN_PROFILE=NO` in place
of the switch, and a fresh `$S/dd2`. (Blanking only the team, with the switch on,
fails the build with "requires a development team".)
Expected: `** BUILD SUCCEEDED **`, no `embedded.provisionprofile`, an ad-hoc
signature (`codesign -dv` shows `Signature=adhoc`), and no
`keychain-access-groups`. Then unregister both apps with `lsregister -u` and
delete `$S`.

- [ ] **Step 6: Build the App Store scheme once with `-allowProvisioningUpdates`**

The first build creates the Mac development profile for
`com.mlxbits.image-studio.appstore`. The owner approved this in the design. Use
`-scheme "MLXBits Image Studio (App Store)" -configuration Debug-AppStore`,
the same scratch path, and `BUNDLE_PYTHON_RUNTIME=NO`.
Expected: `** BUILD SUCCEEDED **`, and the access group in the entitlements ends
in `.appstore`. Unregister the app and delete it.

- [ ] **Step 7: Lint and commit**

```bash
git add Config/Debug.xcconfig Config/AppStore.xcconfig Config/Local.xcconfig.example \
  Resources/MLXBits_Image_Studio_Dev.entitlements Resources/MLXBits_Image_Studio_AppStore_Dev.entitlements \
  project.yml "MLXBits Image Studio.xcodeproj/project.pbxproj"
git commit -m "build: sign Debug with the team from Local.xcconfig and give it the Keychain entitlement"
```
Check `git status` first: `Config/Local.xcconfig` must not appear.

### Task 3: The DMG release carries the Developer ID profile

**Files:**
- Modify: `.github/workflows/release.yml` (before "Archive", the archive
  command, the export options, after "Export archive")

**Interfaces:**
- Consumes: the repo secret `DEVID_PROFILE_BASE64`, which already exists.

- [ ] **Step 1: Edit the workflow**

- Add an "Install provisioning profile" step before "Archive". Copy the App
  Store workflow's step (`.github/workflows/appstore.yml:116-132`), with
  `secrets.DEVID_PROFILE_BASE64` and the file name `devid.provisionprofile`. It
  writes `PROFILE_NAME` to `$GITHUB_ENV`.
- Archive: add `PROVISIONING_PROFILE_SPECIFIER="$PROFILE_NAME" \`.
- ExportOptions: add a `provisioningProfiles` dict mapping
  `com.mlxbits.image-studio` to `${PROFILE_NAME}`. Write the bundle ID out
  literally, or use an env var if the workflow defines one.
- After "Export archive", add a "Check the Keychain entitlement" step:
  ```bash
  APP="build/export/$APP_NAME.app"
  if ! codesign -d --entitlements - "$APP" 2>/dev/null | grep -q com.apple.application-identifier; then
    echo "::error::the app has no application-identifier: the Developer ID profile wasn't applied, so the Keychain can't save secrets"; exit 1
  fi
  ```

- [ ] **Step 2: Validate the YAML**

Run: `actionlint .github/workflows/release.yml` if it's installed. Otherwise,
`ruby -ryaml -e 'YAML.load_file(".github/workflows/release.yml")'`.
Expected: no errors.

- [ ] **Step 3: Run a local Developer ID archive and export (the spec's check)**

1. Install the downloaded profile where Xcode looks:
   `~/Library/Developer/Xcode/UserData/Provisioning Profiles/<UUID>.provisionprofile`.
   The UUID comes from
   `security cms -D -i ~/Downloads/MLXBits_Image_Studio_DMG.provisionprofile`.
2. Archive Release, as `release.yml` does, into the scratchpad with
   `DEVELOPMENT_TEAM` read from `Local.xcconfig`,
   `PROVISIONING_PROFILE_SPECIFIER="MLXBits Image Studio DMG"` and
   `BUNDLE_PYTHON_RUNTIME=NO`.
3. Export with the same options plist the workflow now writes.

Expected: both succeed. The exported app has `embedded.provisionprofile`,
`com.apple.application-identifier`, and `Authority=Developer ID Application`.
The Step 1 check passes on it. Unregister the app and delete the scratch
directory.

- [ ] **Step 4: Commit**

```bash
git add .github/workflows/release.yml
git commit -m "release: sign the DMG with its Developer ID profile so the Keychain can save secrets"
```

### Task 4: Docs

**Files:**
- Modify: `Utilities/KeychainHelper.swift:22-28` (the `baseAttributes` doc comment)
- Modify: `AGENTS.md:381-382` (Secrets)
- Modify: `DEVELOPMENT.md:39-43` (the `Local.xcconfig` paragraph)
- Modify: `docs/plans/2026-10-04-app-store-m1-m2-runtime-and-build-structure.md:1703`

- [ ] **Step 1: Write the docs**

- **KeychainHelper:** the data-protection Keychain needs
  `com.apple.application-identifier` or a Keychain access group, which only a
  provisioning profile grants. Without one, `SecItemAdd` returns −34018. Name
  where each build gets its profile.
- **AGENTS.md:** the same requirement in one sentence. Then the spec's §4 points:
  Debug builds get a profile only with `Config/Local.xcconfig`; the first build
  needs Xcode or `-allowProvisioningUpdates`; "No profiles for" means the
  yearly renewal; worktrees need the file copied in.
- **DEVELOPMENT.md:** `Local.xcconfig` now signs Debug builds too, so they can
  save secrets. Without it they still build and run, but Settings says the
  secrets aren't saved.
- **Old plan doc:** replace the real ID with `ABCDE12345`, the placeholder from
  `Local.xcconfig.example`. Confirm with
  `git grep -c "$(sed -n 's/^DEVELOPMENT_TEAM *= *//p' Config/Local.xcconfig)"`,
  which should print nothing. Never print the ID itself.

- [ ] **Step 2: Lint and commit**

```bash
git add Utilities/KeychainHelper.swift AGENTS.md DEVELOPMENT.md docs/plans/2026-10-04-app-store-m1-m2-runtime-and-build-structure.md
git commit -m "docs: the Keychain needs a provisioning profile; Local.xcconfig signs Debug builds"
```

### Finish

- [ ] Run the full suite:
  `xcodebuild -project "MLXBits Image Studio.xcodeproj" -scheme "MLXBits Image Studio" test`.
  Expected: `** TEST SUCCEEDED **`.
- [ ] Get a fresh-subagent review of the whole branch.
- [ ] Open the PR, titled "Keychain: save the HF token and API key in DMG
  builds (re-enter them once)". The body leads with the evidence (the probe
  table, the v0.20.1 entitlements, the App Store CI log) and lists the hand
  checks.
