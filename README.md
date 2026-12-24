<p align="center">
  <img src="docs/assets/icon.png" width="112" alt="Retongue 应用图标">
</p>

<h1 align="center">Retongue</h1>

<p align="center">
  <strong>用中文写下想说的话，在光标处看看英文怎么说。</strong><br>
  一款可以边打字、边学英语的 macOS 输入法
</p>

<p align="center">
  <a href="https://github.com/TinyPandaGame/Retongue/releases/download/v0.0.1/Retongue-0.0.1-macOS-universal.dmg"><strong>下载 Mac 版 · 0.0.1 预发布</strong></a>
  &nbsp; · &nbsp; <a href="https://github.com/TinyPandaGame/Retongue/releases/tag/v0.0.1">版本说明与校验值</a>
  &nbsp; · &nbsp; <a href="docs/guide.md">使用指南</a>
</p>

<p align="center">macOS 13 及以上 &nbsp;·&nbsp; Apple 芯片与 Intel 通用 &nbsp;·&nbsp; 已签名并通过 Apple 公证</p>

## 为什么做这个输入法

用海外 AI「御三家」的时候，有一家偶尔让我犯嘀咕。怎么我一用中文提问，它好像就「降智」了？同一个问题，换成英文再问，有时回答就更对路。纯属个人体验。

我想试试用英文提问，又不想每次都打开翻译工具，复制、粘贴，再切回聊天窗口。正好我也想学英语，干脆把翻译放进输入法里。

这样，每次按下回车之前，我都能对照着看一眼，刚才自己想说的那句话，用英语可以怎么说。

## 先试一句

切到 Retongue，选「简体中文 → 英文」，像平时一样用拼音打字。选完字稍停一下，译文就会在当前输入框里逐渐出现，光标旁还留着原文，方便对照。

| 我用中文写 | 英文可以这样说 |
| --- | --- |
| 先别急着写代码，我们先把思路理清楚。 | Let’s hold off on coding and think this through first. |
| 我晚点到。 | I’ll be there a bit later. |

第一句里的 **hold off on** 就是「先缓一缓」。下次想说「先别急着做决定」，换成 *hold off on making a decision* 就能用上。

第二句如果不小心选成了「我玩点到」，云端模型可以根据读音和上下文纠正同音字。浮窗里会标出改过的「晚」，方便你核对。

<p align="center">
  <img src="docs/assets/preview.png" width="270" alt="简体中文转英文时，原文浮窗显示「我晚点到」，并高亮纠正后的「晚」字">
</p>

译文出来后，按 <kbd>回车</kbd> 输入译文，按 <kbd>Shift</kbd> + <kbd>回车</kbd> 保留自己打的原文。用云端翻译时，还可以按 <kbd>↓</kbd> 看另一种说法，按 <kbd>↑</kbd> 往回看。

## 装好就能打字

1. 打开 [DMG](https://github.com/TinyPandaGame/Retongue/releases/download/v0.0.1/Retongue-0.0.1-macOS-universal.dmg)，双击「安装 Retongue.pkg」。使用说明和卸载工具也在里面。
2. 从 Mac 菜单栏的输入法菜单选择 **Retongue**。如果没看到，在「系统设置 → 键盘 → 文字输入 → 编辑」里点 ＋ 添加。
3. 在使用引导中选择输入和输出语言。简体中文、繁体中文、英文和粤语可以自由搭配，点双箭头就能对调方向。

| 想怎么用 | 需要准备什么 |
| --- | --- |
| 拼音、粤拼、英文输入，或简繁转换 | 本机完成，无需 API key。 |
| 用 Apple 离线翻译 | macOS 15 及以上，且系统支持所选方向。缺少语言包时会先显示预计大小，确认后才下载。 |
| 用云端模型做整句意译 | 选择服务商和模型，填入自己的 API key。支持 DeepSeek、OpenAI、Claude、Gemini、Kimi 等，也可以自定义接口。 |

**隐私提示**　云端翻译会把当前选好的文字和读音发给所选服务商。如果 Apple 不支持当前系统或翻译方向，且已有云端密钥，Retongue 会提示并自动切换到云端。密钥保存在本机钥匙串，Retongue 不保存原文、读音或译文。

[管理语言包](docs/guide.md#apple-本地翻译) · [配置云端服务](docs/guide.md#云端翻译) · [快捷键](docs/guide.md#试打与快捷键) · [卸载](docs/guide.md#卸载系统版)

---

[从源码构建](docs/development.md) · [反馈问题](https://github.com/TinyPandaGame/Retongue/issues) · [MIT 许可](LICENSE) · [第三方声明](THIRD_PARTY_NOTICES.md)
