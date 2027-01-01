#!/bin/bash
# 生成可以直接导入 iPhone 的“同步短信验证码”快捷指令，包含收到信息时的触发条件。
# 用法：scripts/build-shortcut.sh [App 的包名] [输出文件]
# 侧载工具改写过包名时，需要传入改写后的包名，否则快捷指令找不到 Rime 的动作。
# 只能在 macOS 27 或更高版本上运行：旧系统签名时会丢掉触发条件。签名需要联网。
set -euo pipefail

root=$(cd "$(dirname "$0")/.." && pwd)
bundle=${1:-dev.sor85.rime}
output=${2:-$root/Shortcuts/sync-sms-code.shortcut}
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

python3 - "$bundle" "$work/unsigned.shortcut" <<'PY'
import plistlib, sys, uuid

bundle, output = sys.argv[1:]


def identifier(name):
    return str(uuid.uuid5(uuid.NAMESPACE_URL, f"{bundle}/{name}")).upper()


def trigger(word):
    """信息内容包含 word 时运行。"""
    return {
        "WFTriggerIdentifier": "WFMessageTrigger",
        "WFTriggerUUID": identifier("trigger/" + word),
        "WFTriggerSerializedParameters": {"WFMessageConditions": {
            "WFSerializationType": "WFContentPredicateTableTemplate",
            "Value": {
                "WFActionParameterFilterPrefix": 1,
                "WFContentPredicateBoundedDate": False,
                "WFActionParameterFilterTemplates": [
                    {"Property": "Message", "Operator": 1, "Removable": False, "Values": {"Text": word}},
                ],
            },
        }},
    }


workflow = {
    "WFWorkflowName": "同步短信验证码",
    "WFWorkflowClientVersion": "4000.0.0",
    "WFWorkflowMinimumClientVersion": 900,
    "WFWorkflowMinimumClientVersionString": "900",
    "WFWorkflowIcon": {"WFWorkflowIconStartColor": 463140863, "WFWorkflowIconGlyphNumber": 59771},
    "WFWorkflowImportQuestions": [],
    "WFWorkflowTypes": [],
    "WFQuickActionSurfaces": [],
    "WFWorkflowInputContentItemClasses": ["WFMessageContentItem", "WFStringContentItem"],
    "WFWorkflowOutputContentItemClasses": [],
    "WFWorkflowHasShortcutInputVariables": True,
    "WFWorkflowTriggers": [trigger(word) for word in ["码", "碼", "code"]],
    "WFWorkflowActions": [{
        "WFWorkflowActionIdentifier": f"{bundle}.SyncCodeIntent",
        "WFWorkflowActionParameters": {
            "UUID": identifier("action"),
            # 重签名后的团队 ID 各不相同，这里只能填占位值。
            "AppIntentDescriptor": {
                "TeamIdentifier": "0000000000", "BundleIdentifier": bundle,
                "Name": "Rime", "AppIntentIdentifier": "SyncCodeIntent",
            },
            "message": {
                "WFSerializationType": "WFTextTokenString",
                "Value": {"string": "￼", "attachmentsByRange": {"{0, 1}": {"Type": "ExtensionInput"}}},
            },
        },
    }],
}
with open(output, "wb") as file:
    plistlib.dump(workflow, file, fmt=plistlib.FMT_BINARY)
PY

mkdir -p "$(dirname "$output")"
shortcuts sign --mode anyone --input "$work/unsigned.shortcut" --output "$work/signed.shortcut"
mv "$work/signed.shortcut" "$output"
chmod 644 "$output"
echo "已生成：$output"
