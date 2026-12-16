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

# Local device archives can skip prepare_hollamuse_cn_ios.py. Check the
# actual Flutter inputs so an empty disclosure cannot block onboarding.
if [ "$china_build" = true ]; then
  python3 - <<'PY'
import base64
import os

settings = {}
for entry in os.environ['DART_DEFINES'].split(','):
    key, _, value = base64.b64decode(entry).decode().partition('=')
    settings[key] = value.strip()
for key in ('HOLLAMUSE_AI_DISCLOSURE_ZH', 'HOLLAMUSE_AI_DISCLOSURE_EN', 'HOLLAMUSE_AI_CONSENT_VERSION'):
    if not settings.get(key):
        raise SystemExit(f'error: Missing {key} for Hollamuse data and privacy consent.')
PY
fi
