#!/usr/bin/env bash
# usage: tools/prepare.sh android|windows
set -e
BAK=$(mktemp -d)
cp -r lib "$BAK/lib"
cp pubspec.yaml "$BAK/pubspec.yaml"
flutter create --platforms="$1" --org ir.filetransfer --project-name file_transfer .
rm -rf lib test
cp -r "$BAK/lib" lib
cp "$BAK/pubspec.yaml" pubspec.yaml
