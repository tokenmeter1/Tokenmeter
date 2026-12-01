#!/bin/sh
# Publishes a release on GitHub from packages that are already built: makes the tag and the release, and uploads
# the files. Nothing is built here. Point it at the folder (or folders) the package scripts wrote to:
#
#   scripts/release.sh dist                       the one version found in dist/
#   scripts/release.sh ~/mac-dist ~/linux-dist    packages gathered from several machines
#   scripts/release.sh --version 0.9.0 dist       when the folder holds more than one version
#   scripts/release.sh --dry-run dist             say what would be done, and do nothing
#   scripts/release.sh --draft dist               a draft: on GitHub for you to look at, offered to nobody yet
#
# Run it again with more folders to add to a release that is already there (the Linux packages after the Mac's,
# say): files the release already has are left alone, or uploaded again with --replace.
#
# What goes up: every file named for the version, which is what the package scripts write:
#   Tokenmeter-<version>.dmg                                  scripts/package.sh, on a Mac
#   Tokenmeter-<version>-linux-<arch>.tar.gz and .flatpak     scripts/package-linux.sh, scripts/package-flatpak.sh
#   tokenmeter-service-<version>-<platform>.tar.gz + .sha256  scripts/package-service.sh (the Mac one comes with package.sh)
#   Tokenmeter-<version>-android.apk                          Android/build.sh (signed with your kept key)
#   Tokenmeter-<version>-windows-x64.msi                      Windows/build.ps1 -Msi, on Windows (copy it here)
# The service packages are what the machines of a mesh download when they update: each is checked against its
# .sha256 first, and gets one written when it has none.
#
# Other switches:
#   --commit <sha or branch>   what the tag points at (default: the commit checked out here, which must be on GitHub)
#   --notes <file>             the release's text (default: GitHub's list of what was merged since the last release)
#   --title <text>             default "Tokenmeter <version>"
#   --repo <owner/name>        default tokenmeter1/Tokenmeter
#   --yes                      don't ask before publishing
#
# Needs GitHub's command line tool, signed in once: `brew install gh` (or `sudo dnf install gh`, `sudo pacman -S
# github-cli`), then `gh auth login`. It uses no GitHub Actions minutes.
set -eu

repo=tokenmeter1/Tokenmeter
version=
commit=
notes=
title=
draft=no
dry=no
yes=no
replace=no
folders=

fail() { echo "release.sh: $1" >&2; exit 1; }
need() { [ $# -ge 2 ] || fail "$1 needs a value"; }

while [ $# -gt 0 ]; do
  case "$1" in
    --version) need "$@"; version=$2; shift 2 ;;
    --commit) need "$@"; commit=$2; shift 2 ;;
    --notes) need "$@"; notes=$2; shift 2 ;;
    --title) need "$@"; title=$2; shift 2 ;;
    --repo) need "$@"; repo=$2; shift 2 ;;
    --draft) draft=yes; shift ;;
    --dry-run) dry=yes; shift ;;
    --yes) yes=yes; shift ;;
    --replace) replace=yes; shift ;;
    -h|--help) sed -n '2,31p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    -*) fail "unknown switch $1 (see --help)" ;;
    *)
      [ -d "$1" ] || fail "$1 is not a folder"
      # One folder a line, so a name with spaces stays whole.
      folders="$folders$1
"
      shift ;;
  esac
done
[ -n "$folders" ] || fail "name the folder that holds the packages, such as dist (see --help)"
version=${version#v}
[ -z "$notes" ] || [ -f "$notes" ] || fail "the notes file $notes isn't there"

sum() { if command -v sha256sum >/dev/null 2>&1; then sha256sum "$1" | cut -d' ' -f1; else shasum -a 256 "$1" | cut -d' ' -f1; fi; }

# The packages in the folders: files only, the folders themselves and not what is under them (the package scripts
# leave their staging folders beside the packages).
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
: > "$work/found"
printf '%s' "$folders" | while IFS= read -r folder; do
  for file in "$folder"/Tokenmeter-* "$folder"/tokenmeter-service-*; do
    if [ -f "$file" ]; then echo "$file" >> "$work/found"; fi
  done
done
[ -s "$work/found" ] || fail "no Tokenmeter-… or tokenmeter-service-… files in $(printf '%s' "$folders" | tr '\n' ' ')"

# The version a package's name carries: what follows the name up to the next part that isn't a number or a dot.
version_of() {
  base=$(basename "$1")
  base=${base#tokenmeter-service-}
  base=${base#Tokenmeter-}
  echo "$base" | sed -n 's/^\([0-9][0-9]*\(\.[0-9][0-9]*\)*\).*/\1/p'
}

if [ -z "$version" ]; then
  while IFS= read -r file; do version_of "$file"; done < "$work/found" | grep . | sort -u > "$work/versions"
  count=$(wc -l < "$work/versions" | tr -d ' ')
  [ "$count" -ge 1 ] || fail "no file there carries a version in its name"
  [ "$count" -eq 1 ] || fail "the folders hold several versions ($(tr '\n' ' ' < "$work/versions")): pick one with --version"
  version=$(cat "$work/versions")
fi
echo "$version" | grep -Eq '^[0-9]+(\.[0-9]+)*$' || fail "$version doesn't look like a version (0.9.0)"
tag="v$version"
[ -n "$title" ] || title="Tokenmeter $version"

# This version's files, each name once (the same package in two folders must be the same file).
: > "$work/files"
: > "$work/names"
while IFS= read -r file; do
  [ "$(version_of "$file")" = "$version" ] || continue
  name=$(basename "$file")
  if grep -Fxq "$name" "$work/names"; then
    first=$(grep -F "/$name" "$work/files" | head -1)
    [ "$(sum "$first")" = "$(sum "$file")" ] || fail "$name is in two folders and the two differ: $first and $file"
    continue
  fi
  echo "$name" >> "$work/names"
  echo "$file" >> "$work/files"
done < "$work/found"
[ -s "$work/files" ] || fail "no file for version $version in those folders"

# Each service package against its checksum; one without a checksum file gets it written (in a scratch folder).
cp "$work/files" "$work/packages"
while IFS= read -r file; do
  name=$(basename "$file")
  case "$name" in
    tokenmeter-service-*.tar.gz)
      if grep -Fxq "$name.sha256" "$work/names"; then
        sums=$(grep -F "/$name.sha256" "$work/files" | head -1)
        said=$(cut -d' ' -f1 < "$sums" | tr 'A-F' 'a-f')
        [ "$said" = "$(sum "$file")" ] || fail "$name doesn't match its .sha256 ($sums): build the package again"
      else
        mkdir -p "$work/sums"
        printf '%s  %s\n' "$(sum "$file")" "$name" > "$work/sums/$name.sha256"
        echo "$name.sha256" >> "$work/names"
        echo "$work/sums/$name.sha256" >> "$work/files"
        echo "$name had no .sha256: one is made for the upload."
      fi ;;
  esac
done < "$work/packages"

# What a whole release carries, to say what this one lacks. Nothing here stops the release: a machine whose
# package is missing simply isn't offered this version until the package is added.
missing=
has() { grep -Eq "$1" "$work/names"; }
has "^Tokenmeter-$version\.dmg$" || missing="$missing
  the Mac app (Tokenmeter-$version.dmg, from scripts/package.sh on a Mac)"
has "^tokenmeter-service-$version-macos-arm64\.tar\.gz$" || missing="$missing
  the Mac service package (tokenmeter-service-$version-macos-arm64.tar.gz): Macs of a mesh won't be offered this version"
for arch in x86_64 aarch64; do
  has "^Tokenmeter-$version-linux-$arch\.tar\.gz$" || missing="$missing
  the Linux download for $arch (Tokenmeter-$version-linux-$arch.tar.gz, from scripts/package-linux.sh)"
  has "^tokenmeter-service-$version-linux-$arch\.tar\.gz$" || missing="$missing
  the Linux service package for $arch (tokenmeter-service-$version-linux-$arch.tar.gz): those machines won't be offered this version"
done
has "^Tokenmeter-$version-linux-x86_64\.flatpak$" || missing="$missing
  the Flatpak (Tokenmeter-$version-linux-x86_64.flatpak, from scripts/package-flatpak.sh)"
has "^Tokenmeter-$version-windows-(x64|arm64)\.msi$" || missing="$missing
  the Windows installer (Tokenmeter-$version-windows-x64.msi, from Windows/build.ps1 -Msi on Windows: copy it into this folder)"
if ! has "^Tokenmeter-$version-android\.apk$"; then
  missing="$missing
  the Android app (Tokenmeter-$version-android.apk, from Android/build.sh, which writes it to dist/)"
  # An APK that only has the build's own name says nothing of its version, so it isn't taken: build again.
  printf '%s' "$folders" | while IFS= read -r folder; do
    if [ -f "$folder/Tokenmeter.apk" ]; then
      echo "Note: $folder/Tokenmeter.apk isn't uploaded: its name carries no version. Android/build.sh also writes dist/Tokenmeter-<version>-android.apk."
    fi
  done
fi

# The commit the tag points at: the one checked out here unless another is named. Its own version should be the
# release's, or the tag would name a commit that builds something else.
project_dir=$(cd "$(dirname "$0")/.." && pwd)
if [ -z "$commit" ]; then
  commit=$(git -C "$project_dir" rev-parse HEAD 2>/dev/null) || fail "this isn't a git checkout: name the commit with --commit"
else
  commit=$(git -C "$project_dir" rev-parse --verify "$commit^{commit}" 2>/dev/null) || fail "no commit called $commit in this checkout"
fi
theirs=$(git -C "$project_dir" show "$commit:scripts/package-service.sh" 2>/dev/null | sed -n 's/^version=\${APP_VERSION:-\(.*\)}$/\1/p')
note=
if [ -n "$theirs" ] && [ "$theirs" != "$version" ]; then
  note="Note: commit $(echo "$commit" | cut -c1-7) builds version $theirs, not $version. If the packages were built from another commit, name it with --commit."
fi

echo
echo "Release $tag of $repo (\"$title\")$([ "$draft" = yes ] && echo ", as a draft")"
echo "Tag points at $(echo "$commit" | cut -c1-7) $(git -C "$project_dir" log -1 --format=%s "$commit" 2>/dev/null | cut -c1-70)"
[ -z "$note" ] || echo "$note"
echo "Files:"
while IFS= read -r file; do
  printf '  %-58s %s\n' "$(basename "$file")" "$(du -h "$file" | cut -f1)"
done < "$work/files"
if [ -n "$missing" ]; then
  echo "Not in these folders (add them later by running this again):$missing"
fi
echo

if [ "$dry" = yes ]; then
  echo "Dry run: nothing was tagged or uploaded."
  exit 0
fi

command -v gh >/dev/null 2>&1 || fail "GitHub's command line tool isn't installed. Install it (brew install gh, sudo dnf install gh, sudo pacman -S github-cli), sign in once with: gh auth login"
gh auth status >/dev/null 2>&1 || fail "gh isn't signed in to GitHub. Run: gh auth login"

# The files as arguments, one each, whatever their names hold.
set --
while IFS= read -r file; do set -- "$@" "$file"; done < "$work/files"

if gh release view "$tag" --repo "$repo" >/dev/null 2>&1; then
  # The release is there: add what it lacks.
  gh release view "$tag" --repo "$repo" --json assets --jq '.assets[].name' > "$work/there"
  if [ "$replace" = yes ]; then
    echo "Release $tag exists: uploading $# files, replacing the ones it has."
    ask="Upload and replace?"
  else
    set --
    while IFS= read -r file; do
      grep -Fxq "$(basename "$file")" "$work/there" || set -- "$@" "$file"
    done < "$work/files"
    [ $# -gt 0 ] || { echo "Release $tag already has all of these files. Nothing to do (--replace uploads them again)."; exit 0; }
    echo "Release $tag exists: adding the $# files it doesn't have yet."
    ask="Upload?"
  fi
  if [ "$yes" != yes ]; then
    printf '%s [y/N] ' "$ask"
    read -r answer || answer=
    case "$answer" in y|Y|yes|Yes) ;; *) echo "Nothing was uploaded."; exit 0 ;; esac
  fi
  if [ "$replace" = yes ]; then gh release upload "$tag" "$@" --repo "$repo" --clobber; else gh release upload "$tag" "$@" --repo "$repo"; fi
else
  # The commit must be on GitHub for the tag to point at it.
  gh api "repos/$repo/commits/$commit" --silent >/dev/null 2>&1 || fail "commit $(echo "$commit" | cut -c1-7) isn't on GitHub yet: push it first, or name one that is with --commit"
  if [ "$yes" != yes ]; then
    printf 'Create tag %s and publish%s? [y/N] ' "$tag" "$([ "$draft" = yes ] && echo " as a draft")"
    read -r answer || answer=
    case "$answer" in y|Y|yes|Yes) ;; *) echo "Nothing was tagged or uploaded."; exit 0 ;; esac
  fi
  # gh uploads the files to a draft and publishes it only once they are all there, so nobody is offered half a release.
  if [ -n "$notes" ]; then set -- "$@" --notes-file "$notes"; else set -- "$@" --generate-notes; fi
  if [ "$draft" = yes ]; then set -- "$@" --draft; fi
  gh release create "$tag" --repo "$repo" --target "$commit" --title "$title" "$@"
fi

echo
echo "Done: https://github.com/$repo/releases/tag/$tag"
if [ "$draft" = yes ]; then
  echo "It is a draft: publish it on that page (or with: gh release edit $tag --repo $repo --draft=false) when it looks right."
fi
