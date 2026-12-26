#!/bin/bash
haxe docs/docs.hxml
haxelib run dox -i docs/doc.xml -o pages --title "FoxLite API Reference" -in "foxlite" --toplevel-package foxlite --keep-field-order --include-private -D source-path https://github.com/ShadowEngineTeam/foxlite/tree/master/src