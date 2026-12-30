<p align="center">
  <img src="docs/assets/hero.png" width="100%" alt="Retongue 输入演示。光标旁保留中文原句「我晚点到」，输入框中显示 I’ll be there a bit later.">
</p>

<p align="center">
  <strong>打中文，顺手学一句英文。</strong><br>
  Retongue 把整句翻译放在光标旁，确认后再上屏。支持 Windows 和 macOS。
</p>

| 下载 Retongue 0.0.4 | 系统要求 | 安装与使用 |
| --- | --- | --- |
| [**Windows 正式版 · EXE**](https://github.com/TinyPandaGame/Retongue/releases/download/windows-v0.0.4/Retongue-0.0.4-Windows-x64.exe) | Windows 10 22H2 或 Windows 11，x64 | [Windows 指南](https://github.com/TinyPandaGame/Retongue/blob/windows-v0.0.4/Windows/README.md) · [发布说明与 SHA-256](https://github.com/TinyPandaGame/Retongue/releases/tag/windows-v0.0.4) |
| [**macOS 通用版 · DMG**](https://github.com/TinyPandaGame/Retongue/releases/download/v0.0.4/Retongue-0.0.4-macOS-universal.dmg) | macOS 13 及以上，Apple 芯片或 Intel | [macOS 指南](docs/guide.md) · [预发布说明](https://github.com/TinyPandaGame/Retongue/releases/tag/v0.0.4) |

Windows 安装程序未签名，请对照发布页核对文件校验值。macOS 安装包已公证。两端都可以离线打字，简繁转换也在本机完成。

## 为什么做 Retongue

用海外 AI「御三家」的时候，有一家偶尔让我犯嘀咕。怎么我一用中文提问，它好像就「降智」了？同一个问题，换成英文再问，有时回答就更对路。这纯粹是我的个人体验。

我想试试用英文提问，又嫌每次切到翻译工具、复制、粘贴太麻烦。正好自己也想学英语，干脆把翻译做进输入法里。

现在我照常打中文，停一下，英文就出现在光标处。原文还在旁边，按回车之前正好对照着读一遍。

## 拿一句提问练英语

> 先别急着写代码，我们先把思路理清楚。
>
> Let’s **hold off on** coding and think this through first.

这里的 **hold off on** 就是「先缓一缓」。下次想说「先别急着做决定」，把 *coding* 换成 *making a decision* 就能用上。

| 输入译文 | 输入自己打的原文 | 换一种说法（云端） |
| :---: | :---: | :---: |
| <kbd>回车</kbd> | <kbd>Shift</kbd> + <kbd>回车</kbd> | <kbd>↓</kbd> 看下一条　<kbd>↑</kbd> 往回看 |

## 一句话里夹着英文怎么打？

在「简体中文 → 英文」下，拼音和常用英文可以一口气打完。遇到人名、产品名或容易和拼音混淆的词，按 <kbd>Tab</kbd> 或点候选栏末尾的英文原词，再接着打拼音。

| 试试这样打 | 组成的原句 | 译文示例 |
| :--- | :--- | :--- |
| `wozaiyongGitHubxiedaima` | 我在用GitHub写代码 | I’m using GitHub to write code. |
| `woyong` <kbd>空格</kbd> `Retongue` <kbd>Tab</kbd> `xueyingyu` | 我用Retongue学英语 | I’m using Retongue to learn English. |

选完英文，停下来想一想也没关系。**按回车翻译整句，等译文完整显示后再按回车上屏。** 想保留自己打的原文，按 <kbd>Shift</kbd> + <kbd>回车</kbd>。

## 粘贴、润色和翻译选中的文字

| 操作 | Windows | macOS |
| --- | --- | --- |
| 组句时插入复制的词 | Ctrl + V | ⌘V |
| 用剪贴板里的词开头 | Ctrl + Alt + V | ⌃⌥V |
| 选中文字，按原语言润色 | Ctrl + Alt + P | ⌃⌥P |
| 把选中文字译成另一种语言 | Ctrl + Alt + T | ⌃⌥T |

先看预览，按 **回车** 替换选区，按 **Esc** 取消。Windows 目前支持单行选区，单句和选区最多 280 个字符。macOS 可以保留换行和缩进。[查看 macOS 选区限制](docs/guide.md#润色或翻译已经写好的文字)

云端支持四种场景。平常用「日常沟通」，写游戏对白或按钮选「游戏用语」，写邮件选「正式场合」，和朋友聊天可以试试「轻松调侃」。[查看场景示例和游戏变量保护](docs/guide.md#切换云端翻译场景)

## 选本地翻译，还是云端模型？

简体中文、繁体中文、英文和粤语都可以设为输入或输出语言。点双箭头就能对调方向。拼音、粤拼、英文输入和简繁转换都在本机完成，无需 API key。

两端都能接入云端模型。Apple 本地翻译仅适用于 macOS 15 及以上。下图是 Mac 版的设置。

<table>
  <tr>
    <th width="50%">Apple 本地翻译</th>
    <th width="50%">云端整句意译</th>
  </tr>
  <tr>
    <td valign="top"><img src="docs/assets/local.png" alt="Apple 本地翻译设置和语言包管理" width="100%"></td>
    <td valign="top"><img src="docs/assets/cloud.png" alt="云端翻译的服务商、模型与推理设置" width="100%"></td>
  </tr>
  <tr>
    <td valign="top">macOS 15 起可用。选好支持的语言方向，下载所需的语言包后就能离线翻译。下载前会显示预计大小，由你确认。</td>
    <td valign="top">选好服务商和模型，填入自己的 API key。支持 DeepSeek、OpenAI、Claude、Gemini、Kimi 等，也可以自定义接口。</td>
  </tr>
  <tr>
    <td align="center"><a href="docs/guide.md#apple-本地翻译">下载与移除语言包</a></td>
    <td align="center"><a href="docs/guide.md#云端翻译">选择服务商与模型</a></td>
  </tr>
</table>

**哪些内容会发到云端？** 启用云端翻译后，所选服务商会收到当前选定的文字、读音和场景说明。对选区翻译或润色时会发送选中的文字。密钥保存在 Windows 凭据管理器或 Mac 钥匙串中。Retongue 不保存原文、读音或译文。

## 第一次使用

### Windows

1. 下载 EXE 并运行，允许注册输入法，等待本机生成词表。已有旧版时，切到其他输入法后直接覆盖安装，可以保留设置、场景说明和密钥。
2. 按 **Win + 空格** 选择 **Retongue**。在记事本里输入 `nihao`，按空格选「你好」。如果图标没更新，请注销后重新登录。
3. 从开始菜单打开 **Retongue 设置**，或点击通知区域的黄色 R。想看英文译文时，选择「简体中文 → English」，选好服务商和模型，填入自己的 API key 并保存。

<p align="center">
  <img src="docs/assets/windows-settings.png" width="540" alt="Windows 设置。输入简体中文，输出英文，下方可选择四种场景、翻译服务和模型。">
</p>

[Windows 安装与卸载](https://github.com/TinyPandaGame/Retongue/blob/windows-v0.0.4/Windows/README.md#开始使用) · [Windows 0.0.4 源码](https://github.com/TinyPandaGame/Retongue/tree/windows-v0.0.4/Windows)

### macOS

1. 打开 [DMG 安装包](https://github.com/TinyPandaGame/Retongue/releases/download/v0.0.4/Retongue-0.0.4-macOS-universal.dmg)，双击「安装 Retongue.pkg」。使用说明和卸载工具也在里面。
2. 在菜单栏的输入法菜单中选择 **Retongue**。如果找不到，打开「系统设置 → 键盘 → 文字输入 → 编辑」，点 ＋ 添加。
3. 在引导中选择「简体中文 → 英文」并配置翻译服务。打开备忘录，试着用拼音打「我晚点到」，选完字稍停一下，就能看到开头演示的效果。

**管理 Mac 钥匙串中的密钥**　点眼睛就能直接修改 API key。显示和隐藏时都支持 ⌘A 全选、⌘C 复制、⌘V 粘贴，也可以右键操作。复制时，选中的密钥会以明文进入本机剪贴板。

**在 Mac 上检查更新**　从 0.0.2 起，在输入法菜单或设置底部点「检查更新…」就能查看新版本。使用 0.0.1 的用户请先[手动升级](docs/guide.md#检查更新)。

<p align="center">
  <a href="docs/guide.md#试打与快捷键">macOS 快捷键</a>
  &nbsp; · &nbsp; <a href="https://github.com/TinyPandaGame/Retongue/releases/download/v0.0.4/Retongue-0.0.4-Guide.pdf">下载 macOS 使用说明 PDF</a>
  &nbsp; · &nbsp; <a href="docs/guide.md#卸载系统版">卸载 macOS 版</a>
  &nbsp; · &nbsp; <a href="https://github.com/TinyPandaGame/Retongue/issues">反馈问题</a>
  <br>
  <a href="docs/development.md">从源码构建</a>
  &nbsp; · &nbsp; <a href="LICENSE">MIT 许可</a>
  &nbsp; · &nbsp; <a href="THIRD_PARTY_NOTICES.md">macOS 第三方声明</a> · <a href="https://github.com/TinyPandaGame/Retongue/blob/windows-v0.0.4/THIRD_PARTY_NOTICES.md">Windows 第三方声明</a>
</p>
