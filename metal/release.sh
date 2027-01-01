#!/bin/sh

set -exuo pipefail

RELEASE_DIR="build/Release"
APP="$RELEASE_DIR/Aleph One.app"
ZIP="$RELEASE_DIR/Aleph One.zip"

SIGNING_CERTIFICATE_NAME="Developer ID Application: Zakir Prasad (CFHNL445BB)"

cd Xcode

# Build the app
xcodebuild -arch arm64 -target "Aleph One" DEVELOPMENT_TEAM='' CODE_SIGN_IDENTITY='-' CODE_SIGN_STYLE='Automatic' build

# Sign the app
codesign --force -s "$SIGNING_CERTIFICATE_NAME" --options runtime "$APP" -v

# Make a zip file
ditto -c -k --sequesterRsrc --keepParent "$APP" "$ZIP"

# Submit the zip file for notarization
xcrun notarytool submit "$ZIP" --keychain-profile "notarytool-profile" --wait

# Staple the app (so it can be run without phoning Apple)
xcrun stapler staple "$APP"
xcrun stapler validate "$APP"
spctl --assess -vv "$APP"

# Re-create the zip so it contains the stapled app
ditto -c -k --sequesterRsrc --keepParent "$APP" "$ZIP"

# Draft a Github release

last_release_tag=$(gh release list \
                    --limit=1 \
                    --order=desc \
                    --json "tagName" \
                    --template '{{range .}}{{.tagName}}{{"\n"}}{{end}}')

last_minor_version=$(echo "$last_release_tag" | cut -d '.' -f 2)

if [[ -z "$last_minor_version" ]]; then
  last_minor_version="0"
fi

new_minor_version=$(( $last_minor_version + 1 ))
new_release_tag="v0.$new_minor_version"

commit_sha=$(git rev-parse HEAD)

gh release create \
  --draft \
  --prerelease=true \
  --target="$commit_sha" \
  --title="$new_release_tag" \
  --notes="Check the [README](https://github.com/aanand/alephone/blob/$commit_sha/README.md) for installation instructions." \
  "$new_release_tag" \
  "$ZIP"
