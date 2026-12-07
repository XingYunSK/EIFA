#!/bin/sh
# Flutter passes comma-separated, base64-encoded key=value pairs to Xcode.
set -eu
china_define=$(printf '%s' 'HOLLAMUSE_CN_RELEASE=true' | base64 | tr -d '\r\n')
china_build=false
case ",${DART_DEFINES:-}," in
  *",$china_define,"*) china_build=true ;;
esac
if [ "${HOLLAMUSE_RELEASE_IDENTITY:-}" = hollamuse ]; then
  if [ "$china_build" != true ] || [ "$CONFIGURATION" != Release-prod ]; then
    echo 'Hollamuse signing requires the generated China release Dart defines and the prod archive configuration.' >&2
    exit 1
  fi
elif [ "$china_build" = true ]; then
  echo 'Hollamuse China release requires the generated iOS signing configuration.' >&2
  exit 1
fi
