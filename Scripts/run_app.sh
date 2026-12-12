#!/usr/bin/env bash
set -euo pipefail

# Empaqueta, firma y lanza FinderStamp.app en 1 solo comando sin depender de Xcode.
# Uso:
#   ./Scripts/run_app.sh            # Compila (debug), arma build/FinderStamp.app y la abre
#   ./Scripts/run_app.sh --release  # Compila en release optimizado
#   ./Scripts/run_app.sh --install  # Instala también en ~/Applications y registra Servicios del Finder
#   ./Scripts/run_app.sh --no-open  # Solo empaqueta y firma (útil para CI o verificación)

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"

CONFIGURATION="debug"
OPEN_APP=1
INSTALL_USER_APPS=0

for arg in "$@"; do
  case "$arg" in
    --release)
      CONFIGURATION="release"
      ;;
    --install)
      INSTALL_USER_APPS=1
      ;;
    --no-open)
      OPEN_APP=0
      ;;
    -h|--help)
      sed -n '3,10p' "$0"
      exit 0
      ;;
    *)
      echo "Opción desconocida: $arg" >&2
      exit 1
      ;;
  esac
done

cd "$PROJECT_ROOT"

echo "▸ Compilando FinderStamp ($CONFIGURATION)..."
if [[ "$CONFIGURATION" == "release" ]]; then
  swift build -c release
else
  swift build
fi

BIN_DIR="$(swift build -c "$CONFIGURATION" --show-bin-path)"
EXECUTABLE_SRC="$BIN_DIR/FinderStamp"
RESOURCE_BUNDLE_SRC="$BIN_DIR/FinderStamp_FinderStampCore.bundle"

if [[ ! -f "$EXECUTABLE_SRC" ]]; then
  echo "Error: no se encontró el ejecutable compilado en $EXECUTABLE_SRC" >&2
  exit 1
fi

APP_BUNDLE="$PROJECT_ROOT/build/FinderStamp.app"
CONTENTS_DIR="$APP_BUNDLE/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
RESOURCES_DIR="$CONTENTS_DIR/Resources"

echo "▸ Ensamblando $APP_BUNDLE..."
rm -rf "$APP_BUNDLE"
mkdir -p "$MACOS_DIR" "$RESOURCES_DIR"

cp "$EXECUTABLE_SRC" "$MACOS_DIR/FinderStamp"
chmod +x "$MACOS_DIR/FinderStamp"

# Resolver placeholders de Xcode en Info.plist para que el .app sea válido y estable.
sed \
  -e 's/\$(EXECUTABLE_NAME)/FinderStamp/g' \
  -e 's/\$(PRODUCT_BUNDLE_IDENTIFIER)/com.finderstamp.app/g' \
  -e 's/\$(PRODUCT_NAME)/FinderStamp/g' \
  "$PROJECT_ROOT/AppConfig/Info.plist" > "$CONTENTS_DIR/Info.plist"

if [[ -f "$PROJECT_ROOT/AppConfig/AppIcon.icns" ]]; then
  cp "$PROJECT_ROOT/AppConfig/AppIcon.icns" "$RESOURCES_DIR/AppIcon.icns"
fi

if [[ -d "$RESOURCE_BUNDLE_SRC" ]]; then
  cp -R "$RESOURCE_BUNDLE_SRC" "$RESOURCES_DIR/"
else
  echo "Advertencia: no se encontró $RESOURCE_BUNDLE_SRC" >&2
fi

echo "▸ Validando Info.plist y firmando (ad-hoc)..."
plutil -lint "$CONTENTS_DIR/Info.plist" >/dev/null
codesign --force --deep --sign - "$APP_BUNDLE"

TARGET_TO_OPEN="$APP_BUNDLE"
if [[ "$INSTALL_USER_APPS" -eq 1 ]]; then
  INSTALL_DIR="$HOME/Applications"
  mkdir -p "$INSTALL_DIR"
  rm -rf "$INSTALL_DIR/FinderStamp.app"
  cp -R "$APP_BUNDLE" "$INSTALL_DIR/FinderStamp.app"
  codesign --force --deep --sign - "$INSTALL_DIR/FinderStamp.app"
  TARGET_TO_OPEN="$INSTALL_DIR/FinderStamp.app"
  echo "✓ Instalado en $TARGET_TO_OPEN"
fi

/System/Library/CoreServices/pbs -update 2>/dev/null || true

echo "✓ Listo: $APP_BUNDLE"
if [[ "$OPEN_APP" -eq 1 ]]; then
  echo "▸ Abriendo FinderStamp..."
  open "$TARGET_TO_OPEN"
fi
