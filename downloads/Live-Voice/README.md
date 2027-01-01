# R7 实时语音扩展 · 分卷下载

**任选一种下载方式**。已下载 GitHub 完整 ZIP 的玩家无需再下载分卷。

- [GitHub 完整 ZIP](https://github.com/ZhuoxinLiye/assetto-corsa-pursuit-evolution/releases/download/v0.15.0-R7/Pursuit-Evolution-0.15.0-R7-Live-Voice.zip?download=1)
- Gitee 请先登录，依次下载 [分卷 1](https://gitee.com/lyzx666/assetto-corsa-pursuit-evolution/raw/main/downloads/Live-Voice/Pursuit-Evolution-0.15.0-R7-Live-Voice.zip.001)、[分卷 2](https://gitee.com/lyzx666/assetto-corsa-pursuit-evolution/raw/main/downloads/Live-Voice/Pursuit-Evolution-0.15.0-R7-Live-Voice.zip.002)、[分卷 3](https://gitee.com/lyzx666/assetto-corsa-pursuit-evolution/raw/main/downloads/Live-Voice/Pursuit-Evolution-0.15.0-R7-Live-Voice.zip.003)。把三个文件放在同一目录，保留 .001、.002、.003 后缀。用 7-Zip 打开 .001 解压，另外两卷会自动读取。若得到 ZIP，再解压一次。
- [分卷 SHA-256](SHA256SUMS.txt) · [完整 ZIP 校验](Pursuit-Evolution-0.15.0-R7-Live-Voice.zip.sha256)

## 安装

**只有 Main.zip 主包直接拖进 CM。** Live Voice 扩展请手动解压。

1. 先装 [R7 主包](../../README.md)，退出游戏。Lite 玩家请先按[迁移指南](../../docs/R7/Lite迁移指南.md)切换到 Pursuit。
2. 如已安装旧扩展，把游戏目录下的 `extension/lua/new-modes/player-pursuit/tts` 移出备份，保留主包的 `audio/radio`。
3. 把扩展解压出的 `extension` 合并到含 `acs.exe` 的游戏目录。确认存在 `extension/lua/new-modes/player-pursuit/tts/pursuit-voice.exe`。
4. 进入游戏右侧「Pursuit 设置 → 无线电与音效」，启用警方无线电和 Live Voice。HQ Reports 控制总部复诵，Field Reports 控制一线目击报车。首次本机合成可能需要几秒。
5. 关闭 Live Voice 即可切回预录。要卸载扩展，退出游戏后只移走上述 tts 目录。

主包已含安装说明，亦可查看[在线手册](../../docs/R7/使用说明.md)。
