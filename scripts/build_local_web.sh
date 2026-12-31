#!/bin/sh
# Build the isolated backend client, without legacy seed assets.
set -eu
cd "$(dirname "$0")/.."
root=$PWD
output=$root/build/web-local
if [ -e "$output" ]; then
  echo "Refusing to overwrite $output; move or remove the previous local build." >&2
  exit 1
fi
stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT
mkdir -p "$stage/lib/core/models" "$stage/lib/core/services" "$stage/lib/features"
cp lib/main.dart "$stage/lib/"
cp lib/core/models/backend_*.dart "$stage/lib/core/models/"
cp lib/core/services/backend_*.dart "$stage/lib/core/services/"
cp lib/core/services/export_service.dart "$stage/lib/core/services/"
cp -R lib/features/backend_auth "$stage/lib/features/"
cp -R web "$stage/web"
cp .metadata pubspec.lock "$stage/"
python - "$stage/pubspec.yaml" <<'PY'
import re
import sys
from pathlib import Path
src = Path("pubspec.yaml").read_text()
deps = ["flutter_riverpod", "http", "flutter_appauth", "url_launcher", "share_plus", "excel", "cupertino_icons"]
lines = [re.search(rf"^  {dep}: (.+)$", src, re.M).group(0) for dep in deps]
Path(sys.argv[1]).write_text(
    "name: azs_app\npublish_to: 'none'\nenvironment:\n  sdk: ^3.11.1\n"
    "dependencies:\n  flutter:\n    sdk: flutter\n" + "\n".join(lines) +
    "\nflutter:\n  uses-material-design: true\n"
)
PY
# Fetch a specific upstream package from the registry; no remote code is loaded by the browser.
cd "$stage"
npm pack keycloak-js@26.2.5 --ignore-scripts --silent --pack-destination "$stage"
mkdir -p web/vendor/keycloak
tar -xzf keycloak-js-26.2.5.tgz -C web/vendor/keycloak --strip-components=2 package/lib/keycloak.js
test -s web/vendor/keycloak/keycloak.js
node --check web/azs_identity.js
flutter pub get
flutter build web --target lib/main.dart --release --no-web-resources-cdn \
  --pwa-strategy=none \
  --dart-define=AZS_OIDC_ISSUER=https://keycloak.azs.test:8443/realms/azs-local \
  --dart-define=AZS_API_URL=https://api.azs.test:8000
# Reject accidental bundling of the legacy production-derived payloads.
for name in stations_yandex.json operational_data.json station_equipment.json; do
  if find build/web -name "$name" | grep -q .; then
    echo "Legacy seed asset present in web build" >&2
    exit 1
  fi
done
mkdir -p "$root/build"
mv build/web "$output"
