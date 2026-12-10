#!/usr/bin/env bash
# Erzeugt android/ und ios/ und setzt die nötigen Berechtigungen.
# Einmal ausführen im app/-Ordner:  ./setup_platforms.sh ch.deinname
set -euo pipefail
ORG="${1:-ch.malerrapport}"
flutter create --platforms=android,ios,web --org "$ORG" --project-name malerrapport .
# Biispiel-Test vo flutter create passt nöd zur App
rm -f test/widget_test.dart
rmdir test 2>/dev/null || true

# Android: Internet-Berechtigung auch im Release-Build (Flutter setzt sie nur für Debug)
MAN=android/app/src/main/AndroidManifest.xml
grep -q 'android.permission.INTERNET' "$MAN" || \
  sed -i 's#<application#<uses-permission android:name="android.permission.INTERNET"/>\n    <application#' "$MAN"
# App-Name
sed -i 's#android:label="[^"]*"#android:label="Malerrapport"#' "$MAN"
if [ -f ios/Runner/Info.plist ]; then
  /usr/bin/env python3 - <<'PY'
import re, pathlib
p = pathlib.Path("ios/Runner/Info.plist"); s = p.read_text()
s = re.sub(r"(<key>CFBundleDisplayName</key>\s*<string>)[^<]*(</string>)", r"\1Malerrapport\2", s)
p.write_text(s)
PY
fi
flutter pub get
echo "Fertig. Android: flutter build apk --release   iOS (auf Mac): flutter build ipa"
