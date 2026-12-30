#!/bin/zsh
# Dựng NN Deck cho Mac rồi chép vào thư mục Ứng dụng.
# Cách dùng: zsh Tools/cai-mac.sh
set -e
cd "${0:A:h}/.."
DEST=${DEST:-/Applications}; OUT=build.noindex/cai; NAME="NN Deck.app"

if ! xcodebuild -version >/dev/null 2>&1; then
  echo "Chưa dùng được Xcode. Hãy cài Xcode từ App Store, mở nó một lần và đồng ý điều khoản, rồi chạy lại."
  echo "Nếu đã làm vậy mà vẫn báo lỗi, chạy: sudo xcode-select -s /Applications/Xcode.app"
  exit 1
fi
if [[ $DEST == /Applications ]] && pgrep -xq "NN Deck"; then
  echo "NN Deck đang mở. Hãy thoát app (⌘Q) rồi chạy lại."; exit 1
fi

# Có chứng chỉ Apple Development thì ký bằng nó, để lần cập nhật sau không phải cấp quyền lại. Không có thì ký tạm trên máy này.
TEAM=$(security find-certificate -c "Apple Development" -p 2>/dev/null | openssl x509 -noout -subject 2>/dev/null | sed -nE 's/.*OU ?= ?([A-Z0-9]{10}).*/\1/p') || true
if [[ -n $TEAM && -z $KY_TAM ]] && security find-identity -v -p codesigning | grep -q "Apple Development"; then
  SIGN=(DEVELOPMENT_TEAM=$TEAM -allowProvisioningUpdates); echo "Ký bằng tài khoản Apple của bạn."
else
  SIGN=(CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY=- DEVELOPMENT_TEAM= PROVISIONING_PROFILE_SPECIFIER=); echo "Ký tạm trên máy này."
fi

echo "Đang dựng, lần đầu có thể mất vài phút…"
mkdir -p $OUT
if ! xcodebuild -scheme NNDeckMac -configuration Release -derivedDataPath $OUT $SIGN build >$OUT/nhat-ky.txt 2>&1; then
  echo "Dựng không thành công. Các lỗi:"; grep -E "error:" $OUT/nhat-ky.txt | sort -u | head; echo "Nhật ký đầy đủ: $PWD/$OUT/nhat-ky.txt"; exit 1
fi
APP="$OUT/Build/Products/Release/$NAME"
codesign --verify --deep --strict "$APP"
# Bản cũ được giữ lại cho tới khi chép xong bản mới.
if [[ -e "$DEST/$NAME" ]]; then mv "$DEST/$NAME" "$OUT/ban-cu-$(date +%Y%m%d-%H%M%S).app"; fi
ditto "$APP" "$DEST/$NAME"
echo "Xong. Mở NN Deck trong $DEST."
