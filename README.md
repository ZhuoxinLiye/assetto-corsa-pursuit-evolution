# Pursuit Evolution · 神力科莎单人追捕

## Pursuit Evolution 0.15.0 R7 主包

**[Gitee 下载主包（需登录）](https://gitee.com/lyzx666/assetto-corsa-pursuit-evolution/raw/main/downloads/Pursuit-Evolution-0.15.0-R7-Main.zip) · [GitHub 下载主包](https://github.com/ZhuoxinLiye/assetto-corsa-pursuit-evolution/releases/download/v0.15.0-R7/Pursuit-Evolution-0.15.0-R7-Main.zip?download=1)** · [仓库备用下载](downloads/Pursuit-Evolution-0.15.0-R7-Main.zip) · [SHA-256 校验](downloads/Pursuit-Evolution-0.15.0-R7-Main.zip.sha256)

[GitHub 发行页](https://github.com/ZhuoxinLiye/assetto-corsa-pursuit-evolution/releases/tag/v0.15.0-R7) · Gitee 未登录下载大文件可能提示 403，请先登录或使用 GitHub 下载。

主包自带英文预录无线电和中英字幕。**请下载文件名以 Main.zip 结尾的安装包**，解压后把 extension 和 apps 合并到含 acs.exe 的游戏根目录。仓库根目录的 extension 是旧版 Lite。

## 可选扩展 · Live Voice 实时无线电

**[GitHub 完整 ZIP（159.4 MiB）](https://github.com/ZhuoxinLiye/assetto-corsa-pursuit-evolution/releases/download/v0.15.0-R7/Pursuit-Evolution-0.15.0-R7-Live-Voice.zip?download=1) · [Gitee 三卷下载与安装说明](downloads/Live-Voice/README.md)**

先装 R7 主包，退出游戏，再将扩展的 extension 合并到游戏根目录。进入「Pursuit 设置 → 无线电与音效」，开启警方无线电和 Live Voice 即可听到本机合成的车型、地名与现场报告。主包内早期手册写的“暂未公开”已过时。

## 玩家指南

**[从 Lite 转到 R7](docs/R7/Lite迁移指南.md)** · [R7 特性声明](docs/R7/特性声明.md) · [图文玩家手册](docs/R7/使用说明.md) · [离线 HTML](docs/R7/玩家手册.html) · [文档及原图 ZIP](docs/Pursuit-Evolution-0.15.0-R7-Docs.zip)

R7 包含经典自由追捕、里程碑、递送、限时突围、夜间热度和非法街头竞速。喜欢 Lite 直接开追的节奏，可选 **玩法 0** 并关闭「启用巡航违规触发」。离线 HTML 请下载后用浏览器打开。文档 ZIP 不含 Mod 安装文件。

![R7 玩法预览，开发测试期间脚本触发的实机追捕画面](docs/R7/images/unbound-active.jpg)

---

## Pursuit Lite 0.12.1 下载与使用

**以下教程仅适用于旧版 Lite。** R7 玩家请参阅上方图文手册。

开上自己的车，甩开最多 **8 辆 AI 警车**。通缉等级越高，警车越会主动封路、包夹，甚至派出重型车迎面拦截。拉开 650 米后，还得躲开直升机的视线，撑到冷却结束。

**下载 0.12.1 的 CM 安装包**　[国内下载 · Gitee](https://gitee.com/lyzx666/assetto-corsa-pursuit-evolution/releases/download/v0.12.1/Pursuit-Lite-0.12.1-CM.zip) · [GitHub 下载](https://github.com/ZhuoxinLiye/assetto-corsa-pursuit-evolution/releases/download/v0.12.1/Pursuit-Lite-0.12.1-CM.zip)

发行说明与校验文件　[Gitee](https://gitee.com/lyzx666/assetto-corsa-pursuit-evolution/releases/tag/v0.12.1) · [GitHub](https://github.com/ZhuoxinLiye/assetto-corsa-pursuit-evolution/releases/tag/v0.12.1)

![Imola 实机追捕，警车亮起警灯从红色 GT-R 侧面逼近](docs/images/imola-chase.jpg)

[安装教程](#安装教程) · [第一局](#第一局) · [CM 配置](#cm-配置) · [追捕与脱逃](#追捕与脱逃) · [常见问题](#常见问题)

## 安装教程

准备好 **PC 版 Assetto Corsa（神力科莎）**、**Content Manager（CM）**，并在 CM 的「设置 → Custom Shaders Patch」中确认已安装并启用 **CSP**。本版实测环境为 CM `0.8.2895.40668` 和 CSP `0.3.1-preview2`。

普通 AI 车辆也能当警车，无需另装警车包。截图里的车辆、涂装和赛道需自行准备，警灯效果取决于车型。Lite 保留警笛和直升机旋翼声，未集成无线电语音或交通避让。已安装 2REAL 等外部车流的玩家，请先关闭车流再试驾。

### 用 CM 安装

1. 任选页首的一个下载链接，保存 **`Pursuit-Lite-0.12.1-CM.zip`**。在 Gitee 发行页的「下载」或 GitHub 发行页的 **Assets** 中，选文件名带 `-CM.zip` 的安装包。`.sha256` 用于校验，`Source code` 是源码归档。
2. 打开 CM，把完整 ZIP 拖进窗口，**无需解压**。点击右上角菜单，等安装队列识别出 **Pursuit Lite**，再点「安装」。
3. 安装完成后退出并重新打开 CM。依次进入 **驾驶 → 单机游戏 → 快速游戏 → MORE → Custom modes → Pursuit Lite**。如果已经看到 **PURSUIT LITE** 标签，直接点它即可。
4. 确认页面中央出现两列四行的下拉框。原版 Pursuit 可以保留，加载旧预设可能会切回原版。建议为 Lite 单独保存预设。

<details>
<summary><strong>手动安装、检查目录或卸载</strong></summary>

1. 在 Steam 库中右键 Assetto Corsa，选「管理 → 浏览本地文件」，找到含有 `acs.exe` 的游戏根目录。
2. 解压 CM 安装包，将其中的 `extension` 文件夹合并到游戏根目录。保留原有的其他文件。
3. 对照下面的结构检查路径，尤其注意不要多套一层压缩包目录或 `extension`。然后重启 CM。

```text
assettocorsa/
├── acs.exe
└── extension/lua/new-modes/pursuit-lite/
    ├── manifest.ini
    ├── settings.ini
    ├── mode.lua
    ├── README.txt
    ├── audio/
    │   ├── heli_rotor.ogg
    │   ├── siren_wail.wav
    │   └── siren_yelp.wav
    └── models/
        └── police_heli.kn5
```

卸载时关闭游戏和 CM，只移除 `extension/lua/new-modes/pursuit-lite/`，保留上级目录和其他模式。

</details>

## 第一局

**推荐组合**　Imola · 同车型 · 5 名对手 · 追捕界面「完整」 · 其余默认

1. **选车和赛道。** 选一辆你熟悉、支持 AI 驾驶的车，赛道选 Imola。先用有 AI 线路的布局熟悉追捕。
2. **安排警车。** 在模式设置下方找到「赛事参赛名单类型」，选「同车型」，把对手数量调到 3 至 5 名。想混搭车型时选 `Custom`，用右侧「对手」旁的 **＋** 逐辆添加，共 1 至 8 辆。
3. **出发。** 点 CM 右下角「出发！」。加载完成后点驾驶按钮进入赛道，驶出维修区，在主路加速到 **35 km/h** 以上，再沿路前进约 15 米，让模式识别行驶方向。
4. **确认开局。** 完整界面会在上方弹出「追捕开始」，下方从「等待追捕」变为「追捕中」。看一眼后视镜，前方也可能有警车拦截。

![Imola 起终点直道实机画面，上方提示追捕开始，底部显示一级通缉、计时和三辆追捕警车](docs/images/imola-hud.jpg)

*图中刚进入 1 级通缉，附近有 3 辆追捕警车。右侧名单决定可用车辆，模式会随通缉等级逐步增派警力。*

## CM 配置

![CM 快速游戏中的 Pursuit Lite，两列四行共八个下拉框，下方选择 Custom，右侧列出五辆对手车](docs/images/cm-pursuit-lite.jpg)

*图中是 LA Canyons 的自定义五车名单示例。第一次玩可以直接用「同车型」，无需照搬图中的车辆和地图。*

| 下拉框 | 默认值 | 怎么选 |
| --- | --- | --- |
| 最高通缉等级 | 5 级 | 可选 1 至 5 级。想练习摆脱少量警车，可以先限制在 2 级。 |
| 热度增长 | 标准 · 100% | 50%、100%、150%、200%。数值越高，越快升到下一通缉等级。 |
| 同时出动上限 | 8 辆 | 可选 1 至 8 辆。还受通缉等级、对手数量和车型分工限制。 |
| 地面战术 | 全部 · 含犀牛 | 仅追踪 → 包夹和路障 → 加入撞击和 PIT → 全部。高档包含前面的战术，仅追踪也可能发生自然碰撞。 |
| 直升机 | 4 级出动 | 可关闭或选 1 至 5 级。若出动等级高于最高通缉等级，本局不会出动。 |
| 判定时间 | 标准 · 15 / 2.5 秒 | 前一个数是脱逃冷却时间，后一个数是停车被捕时间。宽松为 10 / 4 秒，严格为 25 / 2 秒。 |
| 追捕界面 | 完整 · 含提示和积分 | 可选关闭、仅状态条、状态条和警告、完整。第一次玩建议保留顶部提示。 |
| 警笛音量 | 标准 · 72% | 可选静音、35%、72%、100%、150%。 |

**想轻松练车**，试试 3 名对手、仅追踪、直升机关闭、判定宽松。**想尽快体验空中追捕**，把直升机改为 1 级出动，热度增长调到 200%。本页 Imola 实机截图采用了后一组设置。

进入游戏后，在暂停菜单中可以微调警笛音量、切换直升机和白天探照灯。展开「追捕界面」各项旁的「位置」，可以分别移动状态条、顶部提示、警告和热度积分，也能恢复默认位置。位置会独立保存，下一局的开关和音量按 CM 配置加载。

## 追捕与脱逃

### 看懂底部状态条

- **火焰和秒表**显示通缉等级与追捕时长。正常追捕每秒增加 1 点热度，超过 160 km/h 或与警车发生碰撞等情况还可能额外加分。
- **左侧红条**朝「被捕」增长，意味着要尽快脱离围堵。**右侧蓝条**朝「逃脱」增长，表示正在拉开与最近警车的距离。
- **追捕警车**统计 650 米内仍参与追捕的车辆。出现「冷却中」后，状态条会显示剩余秒数。

标准热度增长、最高等级为 5 级时，各级警力如下。实际出动车数还取决于名单和「同时出动上限」。

| 通缉等级 | 1 级 | 2 级 | 3 级 | 4 级 | 5 级 |
| --- | ---: | ---: | ---: | ---: | ---: |
| 累计热度门槛 | 0 | 60 | 150 | 270 | 420 |
| 同时出动上限 | 3 辆 | 4 辆 | 5 辆 | 6 辆 | 8 辆 |

### 应对地面拦截

![Imola 弯道实机画面，左前方警车压缩行车空间，另一辆警车贴近 GT-R 右后翼子板](docs/images/imola-intercept.jpg)

- **包夹和 PIT**　警车会尝试封住前后路线，或碰撞后侧车身使你旋转。被贴住后翼子板时，先稳住车身，给出弯留出空间。
- **路障**　开启相应战术后，从 2 级起可能出现。收到警告后提前观察缺口，留够刹车距离。
- **犀牛**　开启「全部 · 含犀牛」并添加至少 3 名对手后，名单中最重的车会承担迎面拦截任务，从 3 级起可能出动。

### 躲开直升机并完成冷却

![Imola 赛道上空的警用直升机，底部 HUD 显示直升机已锁定玩家](docs/images/imola-helicopter.jpg)

*达到设定等级后，首次调度约需 22 秒，直升机还要飞抵现场。图中使用外部摄影机展示空中追踪。*

要赢得这一局，连续满足下面三个条件，直到出现 **「成功脱逃」**。

1. 与最近的追捕警车拉开 **至少 650 米**。
2. 保持车速 **不低于 35 km/h**，即使已经听不到警笛也别停车。
3. 避开直升机的视线。看到「空中监视中」时，可以借助隧道、桥下或树林遮挡。

默认需要连续保持 **15 秒**。任何一个条件中断，冷却都会重新计时。例如，隧道里已经甩掉直升机，但急弯中降到 30 km/h，出弯后仍需重新完成冷却。

### 被捕与重开

警车在同一路面贴近到约 16 米内时，注意两种独立的截停判定。

- **停车被捕**　你的车速低于 14 km/h，且贴近的警车不超过 27 km/h，持续达到所选档位的停车时间就会被捕。标准档为 2.5 秒。
- **低速截停**　即使车轮仍在转，车速低于 20 km/h 且警车持续贴近 5 秒也会被捕。调整「判定时间」不会改变这条规则。

被捕或成功脱逃后，在暂停菜单中选择「重新开始」即可再玩一局。要换车、换地图或更换警车名单，先返回 CM。

## 常见问题

| 现象 | 排查方法 |
| --- | --- |
| CM 拖入后没有安装项 | 检查文件名是否以 `-CM.zip` 结尾。重新下载完整安装包，仍无法识别时按上面的手动安装步骤检查目录。 |
| 找不到 Lite，或仍有整页语音选项 | 完全退出并重启 CM，检查 CSP 是否启用。重新从 MORE 选 **Pursuit Lite**，再保存一份新预设。 |
| 提示「追捕模式不可用」或没有警车 | 检查是否至少有 1 名 AI 对手、赛道是否有足够车位。换到 Imola，用同车型和 3 名对手排除模组车辆或地图问题。 |
| 一直显示「等待追捕」 | 完全离开维修区，回到主路，保持 35 km/h 以上继续向前。若出现「记录路线」，按下方无 AI 线路的步骤操作。 |
| 看不到状态条或提示 | 在 CM 将「追捕界面」改为「完整」，或在游戏暂停菜单中勾选对应项目并恢复默认位置。 |
| 附近已经没有警车，仍无法脱逃 | 观察底部提示，检查车速和直升机视线。进入「冷却中」后保持条件，直到倒计时结束。 |

### 没有 AI 线路的地图能玩吗

部分布局支持实验性追踪，前提是地图允许添加 AI 对手。驶出维修区后连续行驶约 **96 米**，等「记录路线」完成并达到 **35 km/h**。记录期间回到维修区或降到 **8 km/h 以下**会重新计数。

警车会沿你开过的路线追踪。急转、掉头和复杂路口可能影响稳定性，依赖赛道线路的战术也会受到限制。第一次试跑建议选一段连续的直路。

[查看模式源码与运行资源](extension/lua/new-modes/pursuit-lite/) · [安装包内的速查说明](extension/lua/new-modes/pursuit-lite/README.txt) · [反馈问题](https://github.com/ZhuoxinLiye/assetto-corsa-pursuit-evolution/issues)
