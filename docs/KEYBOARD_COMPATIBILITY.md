# Keyboard compatibility / 键盘兼容性

[English](#english) · [简体中文](#中文)

## English

NuPhy Lab supports the following USB profiles. Use a USB data cable and select wired mode. Keep other keyboard control software closed while NuPhy Lab controls the keyboard.

| Model | USB lighting firmware | Per-key LEDs | Function row |
| --- | --- | --- | --- |
| AIR75 V3 ANSI | 1.0.16.6, 1.0.23.6, 2.0.0.7, 2.0.2.8 | 84 | F1–F12 |
| AIR75 V3 ISO | 2.0.0.7, 2.0.2.8 | 85 | F1–F12 |
| AIR75 V3 JIS | 2.0.0.7, 2.0.2.8 | 88 | F1–F12 |
| Kick75 | 4.0.18.6, 5.0.3.8 | 80 | F1–F12 |
| NODE75 LP | 1.0.10.6, 2.0.3.8 | 84 | F1–F12 |
| NODE75 HP | 1.0.10.6 | 82 | F1–F12 |
| NODE100 LP | 1.0.7.6 | 103 | F1–F12 |
| NODE100 HP | 1.0.7.6 | 109 | F1–F12 |
| AIR65 V3 | 1.0.5.6 | 68 | No physical F row |
| AIR100 V3 | 1.0.6.6 | 99 | F1–F12 |

The last version in each row was the latest official keyboard firmware on 2026-12-19. All listed versions passed simulated USB tests with Codex and Claude Code. A recommended update leaves status lights available when the keyboard passes the read-only probe. New firmware still needs physical testing.

AIR75 V3 ISO uses the key backlight for task status and keeps your side-light preference for other keyboards. AIR65 V3 shows task slots F1–F6 on number keys 1–6 without rebinding those keys.

Use the app's firmware check or [official NuPhyIO](https://drive.nuphy.io/) to see available official updates. Unsupported firmware stays read-only. Follow the guidance for the matching model and layout. Existing AIR75 V3 compatibility and Kick75 stock effects remain available where supported.

### AIR75 V3 2.0.0.7

Version 1.2.50 supports USB lighting and function-key control on the ANSI model with official firmware 2.0.0.7. In **AI Assistant → Status lights**, choose backlighting for individual tasks or side LEDs for the overall current batch. Command keys have a separate switch.

On Air75 V3 firmware 2.0.0.7, NuPhy Lab checks the original backlight on the keyboard before taking control. When the session ends, it restores the original settings and verifies the key colors for custom lighting.

If a firmware upgrade leaves Lab asking to confirm earlier function-key restoration, use **Check & restore keys** in AI Assistant after confirming that the connected keyboard is the original one.

Open **Device → Firmware management** for official update and recovery guidance. Export your keyboard configuration in NuPhyIO first. Choose a version matching the model and layout, close NuPhyIO when finished, then reconnect in Lab. For 2.4G use, follow NuPhy's instructions for matching keyboard and receiver firmware.

All profiles include model-specific drawing, animation, game and audio canvases, plus the connection animation on compatible firmware. Artwork and drafts are separated by model. NODE's touch strip is not a paintable key; its indicator apertures show the side-light group together.

AIR65 V3 does not offer automatic F1–F12 takeover. NODE75 / NODE100 touch gestures are kept separate from AI function-key inputs; custom key assignments are preserved.

Except for AIR75 V3, the profiles in the table use ANSI layouts. AIR75 V3 ISO was tested over USB on firmware 2.0.2.8. It has 84 drawable keys and a separate top-module slot. AIR75 V3 JIS has 87 drawable keys and a top-module slot. Its key layout, firmware data, simulated USB output and editor have been checked. Physical JIS testing is pending. The earlier NODE75 LP hardware test covered the previous firmware. First-install permission behavior on another Mac and actual AI command effects must be checked separately.

## 中文

NuPhy Lab 支持以下通过 USB 连接的键盘布局。请使用数据线并选择有线档位；Lab 控制键盘时，请关闭其他键盘控制软件。

| 型号 | USB 灯效固件 | 按键灯位 | F 区 |
| --- | --- | --- | --- |
| AIR75 V3 ANSI | 1.0.16.6, 1.0.23.6, 2.0.0.7, 2.0.2.8 | 84 | F1–F12 |
| AIR75 V3 ISO | 2.0.0.7, 2.0.2.8 | 85 | F1–F12 |
| AIR75 V3 JIS | 2.0.0.7, 2.0.2.8 | 88 | F1–F12 |
| Kick75 | 4.0.18.6, 5.0.3.8 | 80 | F1–F12 |
| NODE75 LP | 1.0.10.6, 2.0.3.8 | 84 | F1–F12 |
| NODE75 HP | 1.0.10.6 | 82 | F1–F12 |
| NODE100 LP | 1.0.7.6 | 103 | F1–F12 |
| NODE100 HP | 1.0.7.6 | 109 | F1–F12 |
| AIR65 V3 | 1.0.5.6 | 68 | 无实体 F 区 |
| AIR100 V3 | 1.0.6.6 | 99 | F1–F12 |

表内列出USB 灯效固件。可通过软件的固件检查或官方 NuPhyIO 查看可用更新；不在支持范围的固件保持只读，请按对应型号和布局的指引操作。AIR75 V3 原有兼容范围及 Kick75 已支持的原生灯效保留。

### AIR75 V3 2.0.0.7

1.2.50 支持 ANSI 型号在官方 2.0.0.7 固件下的 USB 灯光与功能键控制。在 **AI 助手 → 状态灯** 选择背光显示各任务，或选择侧灯显示本轮整体任务。命令键有独立开关。

Air75 V3 使用 2.0.0.7 固件时，NuPhy Lab 会在接管前核对键盘原有背光。结束时会恢复原设置，原先使用自定义灯效的键盘还会逐键校验颜色。

若升级固件后，Lab 提示原按键功能尚未确认，请确认连接的是原来那把键盘，再使用 AI 助手中的 **检查并恢复按键**。

在 **设备 → 固件管理** 查看官方更新与恢复指引。先在 NuPhyIO 导出键盘配置，选择与型号和布局匹配的版本；完成后关闭 NuPhyIO，再回到 Lab 重新连接。使用 2.4G 时，请按官方说明配套更新键盘和接收器。

各型号提供对应的绘图、动画、游戏和声音律动画布，兼容固件可播放连接动画。作品和草稿按型号保存。NODE 触摸条不作为绘图按键；指示灯孔共同显示侧灯组颜色。

AIR65 V3 不提供 F1–F12 自动接管。NODE75 / NODE100 的触摸手势与 AI 功能键输入分开处理，保留自定义键位。

表中除 AIR75 V3 外均为美配。AIR75 V3 欧配已在固件 2.0.2.8 上通过 USB 试灯，有 84 个可绘制键位。日配有 87 个可绘制键位，两者各有一个独立的顶部模块灯位。日配已核对键位、固件资料、模拟 USB 输出和编辑器，实体键盘待测。此前 NODE75 LP 的实机检查针对旧固件。另一台 Mac 的首次安装授权流程，以及 AI 命令的实际效果，需要分别验收。
