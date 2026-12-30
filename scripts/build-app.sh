#!/bin/bash
# Compila e monta "build/Uso Claude.app". Com --install, copia para /Applications.
set -euo pipefail

cd "$(dirname "$0")/.."

swift build -c release
BIN_DIR="$(swift build -c release --show-bin-path)"

APP="build/Uso Claude.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN_DIR/UsoClaude" "$APP/Contents/MacOS/UsoClaude"
cp "$BIN_DIR/UsoClaudeHook" "$APP/Contents/MacOS/uso-claude-hook"
cp "$BIN_DIR/UsoClaudeCLI" "$APP/Contents/MacOS/uso-claude"
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
# Widget (WidgetKit): o SwiftPM não gera extensões, então o .appex é montado aqui com swiftc e assinado
# localmente (ad-hoc) com sandbox e leitura só da pasta de dados do app. Precisa vir antes da assinatura do app.
APPEX="$APP/Contents/PlugIns/UsoClaudeWidget.appex"
mkdir -p "$APPEX/Contents/MacOS"
xcrun swiftc -O -parse-as-library -target "$(uname -m)-apple-macos14.0" -sdk "$(xcrun --show-sdk-path)" \
    Widget/UsoClaudeWidget.swift -o "$APPEX/Contents/MacOS/UsoClaudeWidget"
cp Widget/Info.plist "$APPEX/Contents/Info.plist"
# Assinatura: com uma identidade estável (certificado de assinatura de código no Keychain), o macOS reconhece o app
# entre uma compilação e outra e o "Sempre permitir" do Keychain continua valendo. Sem ela a assinatura é ad-hoc,
# que muda a cada compilação e faz o Keychain pedir a senha de novo (chave do Clockify, por exemplo).
# Escolha: variável USO_CLAUDE_SIGN_IDENTITY, senão um certificado chamado "Uso Claude Dev", senão ad-hoc ("-").
SIGN_ID="${USO_CLAUDE_SIGN_IDENTITY:-}"
if [[ -z "$SIGN_ID" ]] && security find-identity -p codesigning 2>/dev/null | grep -q '"Uso Claude Dev"'; then
    SIGN_ID="Uso Claude Dev"
fi
SIGN_ID="${SIGN_ID:--}"
[[ "$SIGN_ID" == "-" ]] && echo "Assinatura ad-hoc: o Keychain vai pedir a senha de novo depois desta compilação."

codesign --force -s "$SIGN_ID" --entitlements Widget/Widget.entitlements "$APPEX"

codesign --force -s "$SIGN_ID" "$APP"
echo "App gerado em: $APP"

if [[ "${1:-}" == "--install" ]]; then
    pkill -x UsoClaude 2>/dev/null || true
    # Troca por renomeação: o hook (uso-claude-hook) fica fora do ar só pelo instante entre os dois mv,
    # em vez de durante toda a cópia, o que evitaria erros de hook nas sessões abertas do Claude Code.
    DEST="/Applications/Uso Claude.app"
    rm -rf "$DEST.new" "$DEST.old"
    cp -R "$APP" "$DEST.new"
    [[ -d "$DEST" ]] && mv "$DEST" "$DEST.old"
    mv "$DEST.new" "$DEST"
    rm -rf "$DEST.old"
    echo "Instalado em: /Applications/Uso Claude.app"
fi
