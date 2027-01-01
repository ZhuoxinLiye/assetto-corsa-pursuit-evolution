# 从 Pursuit Lite 0.12.1 迁移到 Pursuit Evolution 0.15.0 R7

**Lite 可以保留。** 两个模式在 CM 里分别叫 **Pursuit Lite** 和 **Pursuit**。R7 需要完整的 Main 主包。图文手册和迁移说明均在主包中。下载 Main.zip 即可开始。

## 一次切换成功

1. 在 CM 打开 Pursuit Lite，截下原来的八项设置。把旧快速赛事另存为「Lite 原配置」。想沿用车辆时，把对手名单单独保存为 Race Grids 车阵。
2. 退出游戏和 CM。在 Steam 库中右键 Assetto Corsa，选择「管理 → 浏览本地文件」，确认这里有 `acs.exe`。保留 `extension\lua\new-modes\pursuit-lite`。
3. 以前还装过完整版或开发版的玩家，先把已有的 `extension\lua\new-modes\player-pursuit` 和 `apps\lua\PursuitConfig` 移到游戏目录外，并备份 `cache\pursuit`。只安装过 Lite 可跳过这一步。
4. 打开 CM，直接拖入完整的 `Pursuit-Evolution-0.15.0-R7-Main.zip`，无需解压。点右上角菜单，展开 **Found 2 item**，确认勾选 **Pursuit** 和 **Pursuit Config** 后点该任务的「安装」。只识别一项时，请看手册第 01 节手动安装。不要把新版文件放进 pursuit-lite。
5. 重启 CM，进入「驾驶 → 单机游戏 → 快速游戏 → MORE → Custom modes」，选 **Pursuit**。选择 Imola，添加 4 辆普通 AI，或只载入之前保存的 Race Grids。载入完整 Lite 快速赛事可能把模式切回 Lite。
6. 将「初始玩法模式」设为 **0 经典自由追捕**。进游戏打开右侧「Pursuit 设置 → 玩法模式」，关闭「启用巡航违规触发」。驶出维修区，加速到 35 km/h 以上，体验接近 Lite 的直接起追。
7. 保存一份新的「R7 经典追捕」快速赛事。以后用两份预设分别启动。若使用 2REAL，请关闭它的 Police Chases，避免两套警力同时出现。

## 安装后对照

| 用途 | 游戏根目录下的文件 |
|---|---|
| 旧版 Lite，保留即可 | `extension\lua\new-modes\pursuit-lite\mode.lua` |
| R7 模式 | `extension\lua\new-modes\player-pursuit\mode.lua` |
| R7 游戏内设置面板 | `apps\lua\PursuitConfig\PursuitConfig.lua` |

仍看到 Lite 的两列八项菜单时，先检查 CM 选中的模式。进入里程碑说明已启动 R7，切到玩法 0 即可。右侧没有设置面板时，在 CM 的 Assetto Corsa 应用设置中启用 Pursuit Config，检查 apps 路径后重启。

## Lite 八项设置怎么搬

Lite 的下拉选项需要手动对照。先选警方难度预设，再逐项调整，以免预设覆盖微调。无需复制 Lite 的 settings.ini 或 mode.lua。

| Lite 选项 | R7 位置 | 对照方法 |
|---|---|---|
| 最高通缉等级 | CM → 最高通缉等级 | 选原来的 1～5 级 |
| 热度增长 | CM → 热度上升速度 | 慢速、标准、快速、极速对应 50%、100%、150%、200% |
| 同时出动上限 | CM → 同时出动的警车上限 | 按原值填 1～8，实际还要看对手数量 |
| 地面战术 | 战术与直升机 | 仅追踪时关掉包夹、路障、撞击、PIT 和犀牛。其余三档依次加回包夹与路障、撞击与 PIT、犀牛。主动撞击需要力度大于 0% |
| 直升机 | 战术与直升机 | 关闭支援或设为原来的 1～5 级出动 |
| 判定时间 | 总览与难度 | 按脱逃冷却 / 被拦停秒数填写。宽松 10 / 4，标准 15 / 2.5，严格 25 / 2 |
| 追捕界面 | HUD 界面 | 按需开关状态条、战术警告、提示与积分。想简洁时可再关场景标记、主题仪表和小地图 |
| 警笛音量 | 无线电与音效 | 旧五档为 0%、35%、72%、100%、150%。按需要调到接近的值。只想听警笛时关闭警方无线电 |

## 切回 Lite

保留两版时，退出当前比赛，在 CM 选择 **Pursuit Lite** 或载入「Lite 原配置」。Lite 没有 R7 的车流避让，建议先关闭外部车流。若要彻底移除 R7，先备份设置和生涯，再移走上表中 R7 的两个专属目录，按需恢复原完整版备份。只删除自己新增的 R7 预设。

更多玩法见[玩家手册](使用说明.md)，版本功能见[特性声明](特性声明.md)。
