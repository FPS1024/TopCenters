#!/bin/bash
# TopCenters 一键构建脚本（Linux + Theos）
# 用法: ./build.sh          → 编译并生成 deb (packages/)
#       ./build.sh install  → 编译 + 打包 + 通过 SSH 安装到手机并重启 SpringBoard
#
# 安装需要环境变量: IPHONE_IP（必填）  IPHONE_PORT（默认 22）  IPHONE_PW（默认 alpine）
set -e
cd "$(dirname "$0")"

export THEOS="${THEOS:-$HOME/theos}"
export PATH="$THEOS/bin:$PATH"
TC="$THEOS/toolchain/linux/iphone"
export LD_LIBRARY_PATH="$TC/lib/compat:$TC/lib:${LD_LIBRARY_PATH:-}"

make package

if [ "$1" = "install" ]; then
    IP="${IPHONE_IP:?请设置 IPHONE_IP}"
    PORT="${IPHONE_PORT:-22}"
    PW="${IPHONE_PW:-alpine}"
    DEB=$(ls -t packages/*.deb | head -1)
    echo "[*] 上传 $DEB 到 $IP:$PORT ..."
    if ! command -v sshpass >/dev/null 2>&1; then
        echo "需要 sshpass: sudo apt install sshpass"
        exit 1
    fi
    sshpass -p "$PW" scp -P "$PORT" -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null "$DEB" root@"$IP":/tmp/
    sshpass -p "$PW" ssh -p "$PORT" -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null root@"$IP" \
        "dpkg -i /tmp/$(basename "$DEB") || apt-get install -f -y; chmod 644 /var/jb/usr/lib/TweakInject/TopCenters.*; killall -9 SpringBoard 2>/dev/null || true"
    echo "[*] 已安装并重启 SpringBoard"
fi