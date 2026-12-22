# Pursuit Lite · 神力科莎单人追捕

在 Assetto Corsa 里驾驶自己的车，甩开最多 8 辆 AI 警车。随着通缉等级提高，警车会包夹、设路障、撞击或执行 PIT。重型警车可以迎面拦截，直升机则会从空中追踪你。

**[下载 0.12.1 的 CM 安装包](https://github.com/ZhuoxinLiye/assetto-corsa-pursuit-evolution/releases/download/v0.12.1/Pursuit-Lite-0.12.1-CM.zip)** · [发行说明与校验文件](https://github.com/ZhuoxinLiye/assetto-corsa-pursuit-evolution/releases/tag/v0.12.1) · [完整使用说明](extension/lua/new-modes/pursuit-lite/README.txt)

## 安装与第一局

需要 PC 版 Assetto Corsa、Content Manager（CM）和已启用的 Custom Shaders Patch（CSP）。本版在 CSP 0.3.1-preview2 上测试。

1. 将下载的 `Pursuit-Lite-0.12.1-CM.zip` 整包拖进 CM，在右上角菜单点击「安装」。请使用上面的安装包，GitHub 自动生成的源码压缩包供开发者查看。
2. 重启 CM，进入「驾驶 → 单机游戏 → 快速游戏 → MORE」，选择 **Pursuit Lite**。原版 Pursuit 可与 Lite 并存，加载原版预设会切回原模式。
3. 首局推荐 Imola。选择自己的车，在「同车型」下设置 3 至 5 名对手。也可选「Custom」，在右侧添加指定车辆。普通 AI 车也能当警车，警灯效果取决于车型。
4. 驶出维修区并加速至 35 km/h。警力会分批出动。甩开所有警车至少 650 米，躲开空中监视并保持至少 35 km/h，等冷却结束即可脱逃。

## 设置

CM 的 8 个下拉框占两列四行。暂停菜单可微调警笛音量和 HUD 位置。

| 设置 | 用途 |
| --- | --- |
| 最高通缉等级、热度增长 | 选择 1 至 5 级上限和 50% 至 200% 的升级速度 |
| 同时出动上限、地面战术 | 最多 8 辆，从仅追踪到全战术。犀牛需要至少 3 名对手 |
| 直升机、判定时间 | 选择出动等级或关闭，调整脱逃冷却及停车被捕时间 |
| 追捕界面、警笛音量 | 可关闭、精简或完整显示 HUD，警笛支持静音 |

## 适用范围

- 优先使用有 AI 线路的布局。无线路追踪为实验功能，地图需要允许添加 AI 对手。出维修区后连续行驶约 96 米并达到 35 km/h。记录期间降到 8 km/h 以下会重新计数。
- Lite 保留警笛和直升机旋翼声，未集成无线电语音或交通避让。建议关闭 2REAL 等外部车流。车辆、涂装和赛道需另行安装。
- 模式脚本、配置与运行资源在 [pursuit-lite](extension/lua/new-modes/pursuit-lite/) 目录。手动安装可将安装包内的 `extension` 合并到游戏根目录。卸载只需移除 `extension/lua/new-modes/pursuit-lite`。
