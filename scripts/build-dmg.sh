#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
VERSION="${1:-0.1.0}"
ARCH="$(uname -m)"
DMG_NAME="QuestionTools-${VERSION}-${ARCH}.dmg"
DMG_PATH="${ROOT_DIR}/build/${DMG_NAME}"

echo "==> Building Release QuestionTools.app (version ${VERSION}, arch ${ARCH})..."
"${ROOT_DIR}/scripts/build-app.sh" release

STAGE_DIR="$(mktemp -d)"
trap 'rm -rf "${STAGE_DIR}"' EXIT

echo "==> Assembling DMG staging contents..."
cp -R "${ROOT_DIR}/build/QuestionTools.app" "${STAGE_DIR}/QuestionTools.app"
ln -s /Applications "${STAGE_DIR}/Applications"

mkdir -p "${STAGE_DIR}/Chrome插件"
rsync -a --exclude='.DS_Store' "${ROOT_DIR}/extension/" "${STAGE_DIR}/Chrome插件/"

cat > "${STAGE_DIR}/安装说明.txt" << 'EOF'
QuestionTools 安装与使用说明（macOS Apple Silicon M 系列 + Chrome 浏览器插件）
================================================================================

【第 1 步：安装 macOS 客户端】
1. 将本镜像中的 QuestionTools.app 拖拽到右侧的 Applications（应用程序）文件夹中。
2. 首次在另一台 Mac 上打开时，由于未经过 Apple 商业公证，系统可能会提示「无法验证开发者」或「无法打开」：
   - 方法 A：打开「系统设置 → 隐私与安全性」，拉到最下方找到 QuestionTools，点击「仍要打开」。
   - 方法 B：打开终端执行一行命令即可放行：
     xattr -dr com.apple.quarantine /Applications/QuestionTools.app

【第 2 步：授予权限与配置 AI 模型】
1. 打开 QuestionTools，切换到「配置与权限」页面。
2. 依次授权「辅助功能」与「屏幕录制」（授权屏幕录制后如系统提示需重启应用，关闭重开即可）。
3. 填写 DeepSeek（或其他 OpenAI 兼容模型）的 Base URL、模型名与 API Key，点击「测试连通性」并「保存配置」。

【第 3 步：安装 Chrome 浏览器协同插件（已内置，任选一种方式）】
- 方式 A（推荐，退出镜像后随时可用）：
  1. 在 QuestionTools「配置与权限 → Chrome 浏览器插件协同」点击「导出并打开 Chrome 插件目录」；
  2. 在 Chrome 打开 chrome://extensions/ ，开启右上角「开发者模式」；
  3. 点击「加载已解压的扩展程序」，选择刚打开的 chrome-extension 文件夹；
  4. 点击 QuestionTools 设置页的「复制 Token」，粘贴到 Chrome 插件弹窗并点击「保存并连接」。
- 方式 B：
  直接将本镜像中的「Chrome插件」文件夹拷贝到本地固定位置（如文档目录），再按上面步骤在 Chrome 中加载。

【日常使用】
- 本软件已隐藏 Dock 图标，请通过屏幕顶部菜单栏的极简数字（待机为 0）点击管理窗口、查看解析、暂停监听或退出（关闭主窗口后自动在菜单栏后台静默运行）。
- 在任意学习窗口（浏览器、PDF、电子书等）同一位置「鼠标左键连点 3 次」即可静默识别（识别中顶部菜单栏平滑转圈）：
  * 单选题 / 多选题：顶部菜单栏仅显示低调纯数字（A/B/C/D → 1/2/3/4 组合，如 ABD 显示 124）；
  * 判断题：顶部菜单栏仅显示 1（对）或 2（错）；
  * 简答题：顶部菜单栏显示极简核心词，点击数字可查看完整解析；
  * Chrome 多题页面支持「点哪道解哪道」：在目标题目上或题旁连点 3 次即可只解析该题；识别完成后右击网页任意位置即可在右键菜单中直接查看答案、题目与解析摘要。
EOF

mkdir -p "${ROOT_DIR}/build"
rm -f "${DMG_PATH}"

echo "==> Creating compressed DMG image: ${DMG_PATH}..."
hdiutil create \
  -volname "QuestionTools ${VERSION}" \
  -srcfolder "${STAGE_DIR}" \
  -ov \
  -format UDZO \
  "${DMG_PATH}"

echo "==> DMG ready: ${DMG_PATH}"
ls -lh "${DMG_PATH}"
