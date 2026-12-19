#!/usr/bin/env bash
# Build a fork's unsigned IPA and publish it as a GitHub release of the fork, then ask the
# sidestore-source workflow to refresh source.json.
#
#   scripts/release.sh <lilite|douduo|tiebapure|snapswitch|hupux|fangcun|kazumi|duodeck|sidestore|lun|sail|ytkace|neofreebird> [--no-publish]
#
# Preconditions (checked): the fork checkout is on its release branch, has no tracked changes,
# is pushed (HEAD == origin/<branch>), and its version (<upstream>-mav.N, see fork_version.py)
# has no release yet. ytkace builds in the fork's GitHub Actions (fork-release.yml) instead.
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
app=${1:?usage: release.sh <app> [--no-publish]}
publish=1; [[ ${2:-} == --no-publish ]] && publish=0
source_repo=${SOURCE_REPO:-Mavskero/sidestore-source}

cfg() { python3 -c 'import json,sys; a=next(a for a in json.load(open(sys.argv[1]))["apps"] if a["id"]==sys.argv[2]); print(a.get(sys.argv[3],""))' "$root/apps.json" "$app" "$1"; }
dir="$root/$(cfg dir)"; fork=$(cfg fork); branch=$(cfg releaseBranch); build=$(cfg build); bundle=$(cfg bundleIdentifier)
[[ -d $dir ]] || { echo "unknown app or missing checkout: $app" >&2; exit 2; }

version=$(python3 "$root/scripts/fork_version.py" get "$app")
tag="v$version"
[[ $version == *-mav.* ]] || { echo "$app is at $version; run: scripts/fork_version.py bump $app --commit" >&2; exit 1; }
if gh release view "$tag" -R "$fork" >/dev/null 2>&1; then
  echo "$fork $tag is already released; bump first: scripts/fork_version.py bump $app --commit" >&2; exit 1
fi

cd "$dir"
current=$(git branch --show-current)
[[ $current == "$branch" ]] || { echo "$app: checkout is on '$current', release branch is '$branch'" >&2; exit 1; }
[[ -z $(git status --porcelain --untracked-files=no) ]] || { echo "$app: uncommitted changes" >&2; git status --short --untracked-files=no >&2; exit 1; }
source_git_repo=$(cfg sourceRepo)
if [[ $source_git_repo != "local" ]]; then
  git fetch -q origin "$branch"
  if [[ $publish == 1 && $(git rev-parse HEAD) != $(git rev-parse "origin/$branch") ]]; then
    echo "$app: HEAD is not pushed to origin/$branch (git push origin $branch)" >&2; exit 1
  fi
fi

if [[ $build == ci ]]; then
  workflow=$(cfg ciWorkflow)
  echo "$app builds in CI: running $workflow on $fork@$branch"
  gh workflow run "$workflow" -R "$fork" --ref "$branch"
  echo "Follow it with: gh run watch -R $fork \$(gh run list -R $fork -w $workflow -L1 --json databaseId -q '.[0].databaseId')"
  exit 0
fi

# Machine-specific build settings (dependency caches, tool paths): local/<app>.env, not committed.
if [[ -f "$root/local/$app.env" ]]; then echo "using local/$app.env"; source "$root/local/$app.env"; fi

# Build with the newest installed Xcode (xcode-select may point at an older beta); DEVELOPER_DIR overrides.
if [[ -z ${DEVELOPER_DIR:-} ]]; then
  newest=$(mdfind 'kMDItemCFBundleIdentifier == "com.apple.dt.Xcode"' | while read -r x; do
    printf '%s\t%s\n' "$(defaults read "$x/Contents/version" ProductBuildVersion 2>/dev/null)" "$x"; done \
    | sort -V | tail -1 | cut -f2)
  [[ -n $newest ]] && export DEVELOPER_DIR="$newest/Contents/Developer"
fi
echo "Xcode: $(xcodebuild -version | tr '\n' ' ')"

out="$root/dist/$app"; mkdir -p "$out"
ipa="$out/$(basename "$dir")-$version-unsigned.ipa"
rm -f "$ipa"
case $app in
  lilite)
    bash ./build.sh --release
    cp dist/PiliNative-release-unsigned.ipa "$ipa"
    ;;
  douduo)
    derived="$dir/build/fork-release"
    xcodebuild -project DouDuo.xcodeproj -scheme DouDuo -configuration Release \
      -destination 'generic/platform=iOS' -derivedDataPath "$derived" \
      CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY= build > "$out/xcodebuild.log" 2>&1 \
      || { grep -E ': error:' "$out/xcodebuild.log" | sort -u | head -20 >&2; echo "build failed, log: $out/xcodebuild.log" >&2; exit 1; }
    staging=$(mktemp -d)
    python3 scripts/package_unsigned.py "$derived/Build/Products/Release-iphoneos/DouDuo.app" "$staging"
    mv "$staging"/DouDuo-*-unsigned.ipa "$ipa"
    rm -rf "$staging"
    ;;
  tiebapure)
    # Upstream's own packaging script (Release archive, signature stripped). Its xcodegen
    # consistency gate is skipped: the fork registers its new files in the pbxproj by hand, so
    # the project never matches a fresh `xcodegen generate` (and the first `diff` on PATH here
    # can be one without -u).
    export TIEBAPURE_SKIP_XCODEGEN_CHECK=1
    TIEBAPURE_DERIVED_DATA="$dir/build/fork-release" bash scripts/package-unsigned-ipa.sh > "$out/package.log" 2>&1 \
      || { grep -E ': error:' "$out/package.log" | sort -u | head -20 >&2; tail -20 "$out/package.log" >&2; echo "build failed, log: $out/package.log" >&2; exit 1; }
    cp build/TiebaPure-unsigned.ipa "$ipa"
    ;;
  snapswitch)
    # Same unsigned build as upstream's release.yml (app + widget + capture extension), but with
    # the newest Xcode so the Icon Composer icon (icon.icon) compiles; upstream's CI on Xcode 16.2
    # has to fall back to the empty AppIcon set.
    derived="$dir/build/fork-release"
    xcodebuild -project SnapSwitch.xcodeproj -scheme SnapSwitch -configuration Release \
      -destination 'generic/platform=iOS' -sdk iphoneos -derivedDataPath "$derived" \
      CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY= build > "$out/xcodebuild.log" 2>&1 \
      || { grep -E ': error:' "$out/xcodebuild.log" | sort -u | head -20 >&2; echo "build failed, log: $out/xcodebuild.log" >&2; exit 1; }
    staging=$(mktemp -d)
    mkdir "$staging/Payload"
    ditto "$derived/Build/Products/Release-iphoneos/SnapSwitch.app" "$staging/Payload/SnapSwitch.app"
    # The Locked Camera Capture extension is an ExtensionKit extension, so it lives in Extensions/,
    # not PlugIns/. SideStore only renames (and provisions) PlugIns/*.appex: it turns the app into
    # <id>.<team> but leaves the capture extension at <id>.CaptureExtension, and installd refuses
    # ("Failed to set app extension placeholders"). installd also refuses ExtensionKit extensions in
    # PlugIns/. So pre-rename it to the ID SideStore will give its parent: <id>.<team>.CaptureExtension.
    # (ldid still signs it, with the app's certificate and no entitlements.)
    [[ -n ${SNAPSWITCH_SIDESTORE_TEAM:-} ]] || { echo "set SNAPSWITCH_SIDESTORE_TEAM in local/snapswitch.env (SideStore team ID)" >&2; exit 1; }
    capture="$staging/Payload/SnapSwitch.app/Extensions/SnapSwitchCaptureExtension.appex/Info.plist"
    plutil -replace CFBundleIdentifier -string "$bundle.$SNAPSWITCH_SIDESTORE_TEAM.CaptureExtension" "$capture"
    echo "capture extension: $(plutil -extract CFBundleIdentifier raw "$capture")"
    (cd "$staging" && zip -qry "$ipa" Payload)
    rm -rf "$staging"
    ;;
  hupux)
    # Same unsigned device build as upstream's build.yml (iOS job). Its build phase runs Gradle for
    # the Kotlin shared framework, which needs JDK 17: JAVA_HOME/PATH come from local/hupux.env.
    derived="$dir/ios/HupuX/build/fork-release"
    (cd ios/HupuX && xcodebuild -project HupuX.xcodeproj -scheme HupuX -configuration Release \
      -sdk iphoneos -destination 'generic/platform=iOS' -derivedDataPath "$derived" \
      CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY= build) > "$out/xcodebuild.log" 2>&1 \
      || { grep -E ': error:' "$out/xcodebuild.log" | sort -u | head -20 >&2; echo "build failed, log: $out/xcodebuild.log" >&2; exit 1; }
    staging=$(mktemp -d)
    mkdir "$staging/Payload"
    ditto "$derived/Build/Products/Release-iphoneos/HupuX.app" "$staging/Payload/HupuX.app"
    (cd "$staging" && zip -qry "$ipa" Payload)
    rm -rf "$staging"
    ;;
  fangcun)
    # Unsigned arm64 Sideload build with all simple-edit fonts and isolated experimental native
    # transparent widget support (App Store Release remains public-API-only). Source lives in
    # private harmony-kwgt; Releases are published to public Mavskero/fangcun-ios for SideStore.
    real_dir=$(pwd -P)
    derived="$real_dir/ios/build/fork-release"
    (cd "$real_dir/ios" && xcodebuild -project Fangcun.xcodeproj -scheme Fangcun -configuration Sideload \
      -sdk iphoneos -destination 'generic/platform=iOS' -derivedDataPath "$derived" \
      ARCHS=arm64 ONLY_ACTIVE_ARCH=NO \
      CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY= \
      FANGCUN_EDIT_FONTS=all build) > "$out/xcodebuild.log" 2>&1 \
      || { grep -E ': error:' "$out/xcodebuild.log" | sort -u | head -20 >&2; tail -20 "$out/xcodebuild.log" >&2; echo "build failed, log: $out/xcodebuild.log" >&2; exit 1; }
    staging=$(mktemp -d)
    mkdir "$staging/Payload"
    ditto "$derived/Build/Products/Sideload-iphoneos/Fangcun.app" "$staging/Payload/Fangcun.app"
    # Ad-hoc embed the App Group entitlement in both the extension and host app so SideStore's
    # AltSign/ldid discovers com.apple.security.application-groups and provisions a shared group.
    codesign --force --sign - --entitlements "$real_dir/ios/Config/Group.entitlements" \
      "$staging/Payload/Fangcun.app/PlugIns/FangcunWidgets.appex"
    codesign --force --sign - --entitlements "$real_dir/ios/Config/Group.entitlements" \
      "$staging/Payload/Fangcun.app"
    (cd "$staging" && zip -qry "$ipa" Payload)
    rm -rf "$staging"
    ;;
  kazumi)
    # Same unsigned iOS archive build as upstream's release.yaml (XcodeGen + SPM MPVKit/Fuzi).
    # Optional DanDanPlay credentials (DANDAN_APP_ID / DANDAN_APP_SECRET / DANDAN_API_URL) can
    # live in uncommitted local/kazumi.env.
    command -v xcodegen >/dev/null 2>&1 || { echo "xcodegen required: brew install xcodegen" >&2; exit 1; }
    xcodegen generate --spec ios/project.yml --project ios > "$out/xcodegen.log" 2>&1
    archive="$dir/build/Kazumi.xcarchive"
    derived="$dir/build/fork-release"
    spm="$dir/ios/SourcePackages"
    rm -rf "$archive"
    build_args=(
      -project ios/Runner.xcodeproj -scheme Runner -configuration Release
      -destination 'generic/platform=iOS'
      -derivedDataPath "$derived"
      -archivePath "$archive"
      -clonedSourcePackagesDirPath "$spm"
      CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY= DEVELOPMENT_TEAM=
      "DANDAN_APP_ID=${DANDAN_APP_ID:-}"
      "DANDAN_APP_SECRET=${DANDAN_APP_SECRET:-}"
    )
    [[ -n ${DANDAN_API_URL:-} ]] && build_args+=("DANDAN_API_URL=${DANDAN_API_URL}")
    rc=0
    xcodebuild archive "${build_args[@]}" > "$out/xcodebuild.log" 2>&1 || rc=$?
    git checkout -- ios/Runner/Info.plist >/dev/null 2>&1 || true
    if [[ $rc -ne 0 ]]; then
      grep -E ': error:' "$out/xcodebuild.log" | sort -u | head -20 >&2
      tail -20 "$out/xcodebuild.log" >&2
      echo "build failed, log: $out/xcodebuild.log" >&2
      exit 1
    fi
    staging=$(mktemp -d)
    mkdir "$staging/Payload"
    ditto "$archive/Products/Applications/Runner.app" "$staging/Payload/Runner.app"
    find "$staging/Payload/Runner.app" -type d -name "*.framework" -exec codesign --force --sign - {} \;
    find "$staging/Payload/Runner.app" -type f -name "*.dylib" -exec codesign --force --sign - {} \;
    (cd "$staging" && zip -qry "$ipa" Payload)
    rm -rf "$staging"
    ;;
  duodeck)
    real_dir=$(pwd -P)
    derived="$real_dir/build/fork-release"
    (cd "$real_dir" && xcodebuild -project DuoDeck.xcodeproj -scheme DuoDeck -configuration Release \
      -destination 'generic/platform=iOS' -sdk iphoneos -derivedDataPath "$derived" \
      CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY= build) > "$out/xcodebuild.log" 2>&1 \
      || { grep -E ': error:' "$out/xcodebuild.log" | sort -u | head -20 >&2; tail -20 "$out/xcodebuild.log" >&2; echo "build failed, log: $out/xcodebuild.log" >&2; exit 1; }
    staging=$(mktemp -d)
    mkdir "$staging/Payload"
    ditto "$derived/Build/Products/Release-iphoneos/DuoDeck.app" "$staging/Payload/DuoDeck.app"
    # Pre-rename the ExtensionKit LockedCameraCapture extension for SideStore (same as SnapSwitch).
    [[ -n ${DUODECK_SIDESTORE_TEAM:-} ]] || { echo "set DUODECK_SIDESTORE_TEAM in local/duodeck.env (SideStore team ID)" >&2; exit 1; }
    capture="$staging/Payload/DuoDeck.app/Extensions/DuoDeckCaptureExtension.appex/Info.plist"
    plutil -replace CFBundleIdentifier -string "$bundle.$DUODECK_SIDESTORE_TEAM.CaptureExtension" "$capture"
    echo "capture extension: $(plutil -extract CFBundleIdentifier raw "$capture")"
    (cd "$staging" && zip -qry "$ipa" Payload)
    rm -rf "$staging"
    ;;
  sidestore)
    export PATH="/opt/homebrew/bin:$PATH"
    command -v ldid >/dev/null 2>&1 || { echo "ldid required: brew install ldid" >&2; exit 1; }
    rm -rf SideStore.xcarchive SideStore.ipa Payload
    make -B build > "$out/build.log" 2>&1 \
      || { grep -E ': error:' "$out/build.log" | sort -u | head -20 >&2; tail -20 "$out/build.log" >&2; echo "build failed, log: $out/build.log" >&2; exit 1; }
    make fakesign >> "$out/build.log" 2>&1 \
      || { tail -20 "$out/build.log" >&2; echo "fakesign failed, log: $out/build.log" >&2; exit 1; }
    make ipa >> "$out/build.log" 2>&1 \
      || { tail -20 "$out/build.log" >&2; echo "ipa packaging failed, log: $out/build.log" >&2; exit 1; }
    mv SideStore.ipa "$ipa"
    rm -rf SideStore.xcarchive build
    ;;
  lun)
    # Keep the browser settings entry. SideStore's final signing profile
    # determines whether iOS offers Lun as a default browser.
    derived="$dir/build/fork-release"
    xcodebuild -project Search.xcodeproj -scheme Search -configuration Release \
      -sdk iphoneos -destination 'generic/platform=iOS' -derivedDataPath "$derived" \
      CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY= DEVELOPMENT_TEAM= \
      SWIFT_ACTIVE_COMPILATION_CONDITIONS="DEFAULT_BROWSER SIDESTORE" build > "$out/xcodebuild.log" 2>&1 \
      || { grep -E ': error:' "$out/xcodebuild.log" | sort -u | head -20 >&2; tail -20 "$out/xcodebuild.log" >&2; echo "build failed, log: $out/xcodebuild.log" >&2; exit 1; }
    staging=$(mktemp -d)
    mkdir "$staging/Payload"
    ditto "$derived/Build/Products/Release-iphoneos/Lun.app" "$staging/Payload/Lun.app"
    # Carry only the browser request through to SideSign, without the
    # upstream team's push or iCloud entitlements.
    python3 - "$staging" <<'PY'
import pathlib, plistlib, sys
stage = pathlib.Path(sys.argv[1])
info = plistlib.loads((stage / "Payload/Lun.app/Info.plist").read_bytes())
schemes = {s for entry in info.get("CFBundleURLTypes", []) for s in entry.get("CFBundleURLSchemes", [])}
key = "com.apple.developer.web-browser"
requested = plistlib.loads(pathlib.Path("Sources/Search.entitlements").read_bytes())
if not {"http", "https"} <= schemes or requested.get(key) is not True:
    sys.exit("Lun must declare both web URL schemes and the default browser entitlement")
(stage / "Lun.entitlements").write_bytes(plistlib.dumps({key: True}))
PY
    codesign --force --sign - --entitlements "$staging/Lun.entitlements" "$staging/Payload/Lun.app"
    codesign --verify --strict "$staging/Payload/Lun.app"
    (cd "$staging" && zip -qry "$ipa" Payload)
    rm -rf "$staging"
    ;;
  sail)
    # Unsigned Release build of SailfishBrowser/iOS (XcodeGen iOS/project.yml -> SailBrowser.app).
    # SAIL_DEFAULT_BROWSER=NO and SAIL_ICLOUD_SYNC=NO keep restricted entitlements off for sideloading.
    command -v xcodegen >/dev/null 2>&1 || { echo "xcodegen required: brew install xcodegen" >&2; exit 1; }
    (cd iOS && xcodegen generate --quiet) > "$out/xcodegen.log" 2>&1
    derived="$dir/iOS/.build/fork-release"
    build_num=$(TZ=UTC git show -s --format=%cd --date=format-local:%Y%m%d%H%M HEAD)
    (cd iOS && xcodebuild -project SailBrowser.xcodeproj -scheme SailBrowser -configuration Release \
      -sdk iphoneos -destination 'generic/platform=iOS' -derivedDataPath "$derived" \
      CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY= DEVELOPMENT_TEAM= \
      SAIL_DEFAULT_BROWSER=NO SAIL_ICLOUD_SYNC=NO CURRENT_PROJECT_VERSION="$build_num" build) > "$out/xcodebuild.log" 2>&1 \
      || { grep -E ': error:' "$out/xcodebuild.log" | sort -u | head -20 >&2; tail -20 "$out/xcodebuild.log" >&2; echo "build failed, log: $out/xcodebuild.log" >&2; exit 1; }
    staging=$(mktemp -d)
    mkdir "$staging/Payload"
    ditto "$derived/Build/Products/Release-iphoneos/SailBrowser.app" "$staging/Payload/SailBrowser.app"
    (cd "$staging" && zip -qry "$ipa" Payload)
    rm -rf "$staging"
    ;;
  *) echo "no local build recipe for $app" >&2; exit 2 ;;
esac

# The IPA must carry exactly the version the source will advertise.
read -r got_bundle got_version got_build < <(python3 - "$ipa" <<'PY'
import plistlib, re, sys, zipfile
with zipfile.ZipFile(sys.argv[1]) as z:
    name = next(n for n in z.namelist() if re.fullmatch(r"Payload/[^/]+\.app/Info\.plist", n))
    info = plistlib.loads(z.read(name))
print(info["CFBundleIdentifier"], info["CFBundleShortVersionString"], info["CFBundleVersion"])
PY
)
[[ $got_bundle == "$bundle" && $got_version == "$version" ]] || {
  echo "IPA mismatch: $got_bundle $got_version, expected $bundle $version" >&2; exit 1; }
echo "built $ipa ($got_version build $got_build, $(du -h "$ipa" | cut -f1))"
[[ $publish == 1 ]] || exit 0

upstream=$(cfg upstream)
source_git_repo=$(cfg sourceRepo)
previous=$(git tag --list 'v*-mav.*' --sort=-v:refname | head -1)
notes=$(mktemp)
{
  echo "$(cfg name) ${version}（build ${got_build}）"
  echo
  if [[ -n $upstream ]]; then
    echo "基于上游 ${upstream} $(python3 -c 'import re,sys; print(re.sub(r"-mav\.\d+$","",sys.argv[1]))' "$version")。"
  else
    echo "iOS 个人构建（未签名 IPA，供 SideStore 签名安装）。"
  fi
  echo
  echo "**Changes**"
  git log --no-merges --pretty='- %s' "${previous:+$previous..}HEAD" | grep -v 'chore(version)' | head -40 || true
} > "$notes"
if [[ -n $source_git_repo && $source_git_repo != "$fork" ]]; then
  gh release create "$tag" "$ipa" -R "$fork" --title "$(cfg name) $version" --notes-file "$notes"
  git tag -f "$tag" HEAD
  [[ $source_git_repo == "local" ]] || git push -q origin "refs/tags/$tag" || true
else
  gh release create "$tag" "$ipa" -R "$fork" --target "$(git rev-parse HEAD)" --title "$(cfg name) $version" --notes-file "$notes"
  git fetch -q origin --tags
fi
rm -f "$notes"
gh workflow run update-source.yml -R "$source_repo" >/dev/null 2>&1 \
  && echo "triggered $source_repo update-source" \
  || echo "note: could not trigger $source_repo update-source (it also runs on a schedule)"
