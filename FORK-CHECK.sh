#!/usr/bin/env bash
# dsh-go fork：合并上游后复核全部不变量（§1.1–§1.23）。
# 用法：check.sh            → 查 GitHub 上的 custom 分支（默认）
#      check.sh --local    → 查 /root/workspace/dsh-Go 工作树
set -u
cd "$(dirname "$0")"
MODE="${1:-remote}"
TOK=$(grep -o 'github_pat_[A-Za-z0-9_]*' /root/.dsh/ACCOUNT.md | head -1)
pass=0; fail=0
ok()   { printf '  \033[32mPASS\033[0m %s\n' "$1"; pass=$((pass+1)); }
bad()  { printf '  \033[31mFAIL\033[0m %s\n' "$1"; fail=$((fail+1)); }
# need <path> <needle> <exact-count|-> <label>
need() {
  local p="$1" n="$2" want="$3" label="$4" body cnt
  if [ "$MODE" = "--local" ]; then
    body=$(cat "/root/workspace/dsh-Go/$p" 2>/dev/null) || body=""
  else
    body=$(python3 - "$TOK" "$p" <<'PY' 2>/dev/null
import sys,json,base64,urllib.request
tok,path=sys.argv[1],sys.argv[2]
H={'Authorization':'Bearer '+tok}
def g(u): return json.loads(urllib.request.urlopen(urllib.request.Request(u,headers=H),timeout=90).read())
d=g(f'https://api.github.com/repos/AbelDuan/dsh-Go/contents/{path}?ref=custom')
if d.get('content'): print(base64.b64decode(d['content']).decode(),end='')
else:
    b=g('https://api.github.com/repos/AbelDuan/dsh-Go/git/blobs/'+d['sha']); print(base64.b64decode(b['content']).decode(),end='')
PY
)
  fi
  [ -z "$body" ] && { bad "$label（读不到 $p）"; return; }
  cnt=$(printf '%s' "$body" | grep -c -F -- "$n" || true)
  if [ "$want" = "-" ]; then
    [ "$cnt" -gt 0 ] && ok "$label（$cnt）" || bad "$label（0）"
  else
    [ "$cnt" = "$want" ] && ok "$label（$cnt）" || bad "$label（$cnt，期望 $want）"
  fi
}
A=app/android/app/src/main/kotlin/io/github/ccch1mneyyy/dsh_app
echo "== 状态条 / 光晕（§1.6 §1.12 §1.13）"
need app/lib/ui/plugins/native/composer_strip.dart 'AnimatedSwitcher(' 1 'composer_strip 只有一个 AnimatedSwitcher'
need $A/phone/a11y/EdgeBeamModel.kt 'WIDTH_DP = 8.4f' 1 'beam 宽度 8.4'
need $A/phone/a11y/EdgeBeamModel.kt 'SQUARE_BELOW_DP = 14f' 1 'beam 方角 14'
need $A/phone/a11y/EdgeBeamModel.kt 'rim = 0.63f' 1 'beam 暗色 rim 0.63'
need $A/phone/a11y/EdgeBeam.kt 'uniform float4 radii' 1 'beam 四角半径'
need $A/phone/a11y/EdgeBeam.kt 'r < 0.5' 1 'beam 圆角判定'
echo "== 宠物（§1.2 §1.4 §1.8 §1.9 §1.14）"
need $A/phone/a11y/PhoneA11yService.kt 'computeImmersive' 3 'immersive 计算'
need $A/phone/a11y/PhoneA11yService.kt 'invalidateOverlayWindowContext' 5 '窗口上下文失效'
need $A/pet/OverlayPolicy.kt 'val asking = bubble != null || holding' 1 '气泡/托举判定'
need $A/pet/OverlayPolicy.kt '"locked"' 1 '锁屏短语'
need $A/pet/PetOverlay.kt 'marginX = 0' 4 '吸附 marginX=0'
need $A/pet/PetOverlay.kt 'gap, usableArea()' 1 'liftAsk 用 usableArea'
need $A/pet/EdgeSnap.kt 'FLING_PX_PER_S' - '甩动阈值'
need $A/pet/EdgeSnap.kt 'aboveIme' - '键盘上方'
echo "== 高 RTT（§1.15）"
need runtime/direct/proot-dns.mjs 'setDefaultAutoSelectFamilyAttemptTimeout(1500)' 1 'proot-dns 1500'
need runtime/lib/rtbuild.py 'network-family-autoselection-attempt-timeout=1500' 1 'rtbuild 1500'
echo "== 任务条（§1.16）"
need app/lib/ui/chat/dock/tasks_bar.dart 'DockTaskKind' - 'DockTaskKind'
need app/lib/ui/chat/dock/tasks_bar.dart 'hasWork' - 'hasWork'
need app/lib/ui/chat/dock/chat_dock.dart 'TasksDockSlot' - 'TasksDockSlot 在位'
need app/lib/ui/chat/chat_screen.dart 'TasksDockSlot(sessionId: sessionId)' 1 'chat_screen 插槽'
need app/lib/l10n/gen/app_localizations.dart 'dockTasksCurrent' - 'l10n dockTasks key'
need app/lib/state/interrupted_turns_state.dart 'outcomeFromEvents' - '中断读取'
echo "== 白屏（§1.17）"
need app/android/app/src/main/AndroidManifest.xml 'io.flutter.embedding.android.RenderMode' 1 'RenderMode=texture'
need app/android/app/src/main/AndroidManifest.xml 'android:value="texture"' 1 'texture 值'
need $A/MainActivity.kt 'flutterTextureView' - 'refreshRate 认 TextureView'
echo "== 锁屏唤醒（§1.18 §1.21）"
need $A/phone/PhoneAndroidShell.kt 'wakesWhileLocked' 2 'wakesWhileLocked'
need $A/phone/PhoneAndroidShell.kt 'if (locked() && !waking)' 1 'run 放行白名单'
need $A/phone/PhoneCore.kt 'wakesWhileLocked' 1 'prepareCall 放行唤醒'
need app/android/app/src/main/AndroidManifest.xml 'android:launchMode="singleTask"' 1 '单任务'
need $A/phone/a11y/PhoneA11yService.kt 'SCREEN_OFF) stopAll' 0 '无障碍服务不再 stopAll'
need $A/phone/PhoneControl.kt 'stopAll("熄屏"' 0 'PhoneControl 不再 stopAll'
need $A/phone/PhoneAndroidShell.kt 'wakesWhileLocked' 2 'wakesWhileLocked'
need $A/phone/PhoneAndroidShell.kt 'if (locked() && !waking)' 1 'gate 放行白名单'
echo "== 空闲持有者回收（§1.20）"
need $A/phone/PhoneTaskSessions.kt 'reclaimIdleMain' 3 'reclaimIdleMain（定义+两处调用）'
echo "== root 中继（§1.23）"
need $A/phone/shell/RootRelay.kt 'startServer' 2 'App 内嵌 relay 服务端（定义+调用）'
need $A/phone/shell/RootRelay.kt 'RETRY_MS' 2 'bring-up 30s 重试'
need $A/runtime/DshService.kt 'RootRelay.ensure' 1 '服务启动时 bring-up'
echo "== root 通道 / 始终允许（§1.10 §1.11）"
need $A/runtime/DshService.kt 'RootRelay' - 'RootRelay 引用'
need $A/phone/PhoneCore.kt '{ env.policies().alwaysAllowEnabled }' 1 'shell 传 alwaysAllow'
echo
printf '结果：%d 通过，%d 失败\n' "$pass" "$fail"
[ "$fail" -eq 0 ] || exit 1
