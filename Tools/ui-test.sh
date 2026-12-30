#!/bin/zsh
# Chạy kiểm thử giao diện: app iPhone trên trình giả lập + Mac Agent thật (dữ liệu thử riêng).
# Cách dùng: Tools/ui-test.sh <UDID trình giả lập> [bài kiểm tra…]
set -e
cd "${0:A:h}/.."
W=${WORK:-build.noindex/ui}; mkdir -p $W/shots; W=${W:A}; UDID=$1; PORT=47811; HP=47812
APP="build.noindex/dd/Build/Products/Debug/NN Deck.app"
rm -rf "$W/app" "$W/app-cu" "$W/swap"; mkdir -p "$W/app" "$W/app-cu"
ditto "$APP" "$W/app/NN Deck.app"; NEW=$APP; APP="$W/app/NN Deck.app"
if lsof -nP -iTCP:$PORT -iTCP:$HP -sTCP:LISTEN; then echo "Cổng thử đang bận"; exit 1; fi
rm -rf $W/home $W/hits $W/pin; touch $W/hits
python3 - $HP $W/hits <<'PY' &
import sys,http.server
class H(http.server.BaseHTTPRequestHandler):
    def do_POST(s):
        s.rfile.read(int(s.headers.get("Content-Length") or 0)); open(sys.argv[2],"a").write(s.path.strip("/")+"\n"); s.send_response(200); s.end_headers()
    do_GET=do_POST
    def log_message(s,*a): pass
http.server.ThreadingHTTPServer(("127.0.0.1",int(sys.argv[1])),H).serve_forever()
PY
HTTP=$!
NNDECK_HOME=$W/home NNDECK_PORT=$PORT NNDECK_PIN_FILE=$W/pin "$APP/Contents/MacOS/NN Deck" >$W/agent.log 2>&1 &
AGENT=$!
# Khi bài kiểm tra tạo tệp swap: chép bản mới đè vào chỗ app đang chạy, như lúc cài thật.
( while [ ! -e "$W/swap" ]; do sleep 0.5; done; mv "$APP" "$W/app-cu/"; ditto "$NEW" "$APP"; touch "$APP/Contents/MacOS/NN Deck" ) &
SWAP=$!
# Sau khi tự khởi động lại, Mac Agent thử có số tiến trình khác nên tìm theo cổng thử.
trap 'kill $HTTP $SWAP $AGENT $(lsof -nP -t -iTCP:$PORT -sTCP:LISTEN) 2>/dev/null' EXIT
sleep 2
TEST_RUNNER_AGENT_HOST=127.0.0.1 TEST_RUNNER_AGENT_PORT=$PORT TEST_RUNNER_PIN_FILE=$W/pin TEST_RUNNER_HITS=$W/hits TEST_RUNNER_SWAP=$W/swap TEST_RUNNER_AGENT_LOG=$W/agent.log \
TEST_RUNNER_HIT_URL=http://127.0.0.1:$HP TEST_RUNNER_SHOTS=$W/shots \
xcodebuild test -scheme NNDeck -derivedDataPath build.noindex/dd -destination "id=$UDID" ${(@)${(@)argv[2,-1]}/#/-only-testing:NNDeckUITests/NNDeckUITests/} >$W/test.log 2>&1 || true
grep -E "error:|Test Case.*(passed|failed)|\*\* TEST" $W/test.log | sort -u | cut -c1-300
