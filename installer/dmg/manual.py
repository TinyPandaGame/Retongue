#!/usr/bin/env python3
"""Build Retongue's offline, three-page guide on macOS."""

import argparse
from pathlib import Path

from reportlab.lib.colors import HexColor
from reportlab.lib.utils import ImageReader
from reportlab.pdfbase import pdfmetrics
from reportlab.pdfbase.ttfonts import TTFont
from reportlab.pdfgen.canvas import Canvas


WIDTH, HEIGHT = 840, 630
LEFT, RIGHT = 44, WIDTH - 44
PAPER, INK, BODY, MUTED = "#FFFCF6", "#35251E", "#493A32", "#776459"
AMBER, HONEY, LIGHT, LINE = "#995117", "#FFCD79", "#FFF0D7", "#E3D8CA"
BROWN = "#503428"
SECTIONS = ("安装与设置", "试打与快捷键", "帮助与卸载")


def register_fonts():
    # Use the simplified Chinese faces of the system collections. ReportLab
    # embeds the required glyphs so the PDF needs no fonts on the reader's Mac.
    for name, filename, face in [
        ("Body", "STHeiti Light.ttc", 1),
        ("Heading", "STHeiti Medium.ttc", 1),
        ("NavNumber", "Avenir Next.ttc", 0),
        ("Latin", "Avenir Next.ttc", 2),
    ]:
        pdfmetrics.registerFont(TTFont(name, f"/System/Library/Fonts/{filename}", subfontIndex=face))


class Guide:
    """Coordinates are in points, measured from the top left of each page."""

    def __init__(self, canvas, version):
        self.c = canvas
        self.version = version
        self.wordmark = ImageReader(str(Path(__file__).with_name("Brand.png")))

    def text(self, x, y, value, size=14, font="Body", color=BODY, *, center=False, limit=RIGHT):
        width = pdfmetrics.stringWidth(value, font, size)
        if center:
            x -= width / 2
        if x + width > limit or x < LEFT or y > HEIGHT:
            raise ValueError(f"Text outside its column at ({x}, {y}), end {x+width} > {limit}: {value}")
        missing = [ch for ch in value if not pdfmetrics.getFont(font).face.charToGlyph.get(ord(ch))]
        if missing:
            raise ValueError(f"Missing glyphs in {font}: {missing}")
        self.c.setFont(font, size)
        self.c.setFillColor(HexColor(color))
        self.c.drawString(x, HEIGHT - y, value)
        return x + width

    def lines(self, x, y, *rows, limit=RIGHT, color=BODY, size=14, leading=23):
        for i, row in enumerate(rows):
            self.text(x, y + i * leading, row, size, color=color, limit=limit)

    def box(self, x, y, w, h, radius, color):
        self.c.setFillColor(HexColor(color))
        self.c.roundRect(x, HEIGHT - y - h, w, h, radius, fill=1, stroke=0)

    def line(self, start, end, color=LINE, thickness=1):
        self.c.setStrokeColor(HexColor(color))
        self.c.setLineWidth(thickness)
        self.c.line(start[0], HEIGHT - start[1], end[0], HEIGHT - end[1])

    def arrow(self, x, y, length, color):
        sign = 1 if length > 0 else -1
        tip = x + length, y
        self.line((x, y), tip, color, 1.6)
        for dy in (-5, 5):
            self.line((tip[0] - 6 * sign, y + dy), tip, color, 1.6)

    def page(self, number, title, intro):
        key = f"part-{number}"
        self.c.bookmarkPage(key)
        self.c.addOutlineEntry(SECTIONS[number - 1], key)
        self.box(0, 0, WIDTH, HEIGHT, 0, PAPER)
        self.c.drawImage(self.wordmark, LEFT - 1, HEIGHT - 57, 132, 35,
                         preserveAspectRatio=True, anchor="w", mask="auto")
        self.text(198, 44, f"使用说明   {self.version}", 12, "Body", MUTED, limit=425)
        self.line((LEFT, 69), (RIGHT, 69))
        for i, (x, label) in enumerate(zip((450, 570, 696), SECTIONS), start=1):
            active = i == number
            self.text(x, 44, f"0{i}", 12, "NavNumber", AMBER if active else MUTED)
            end = self.text(x + 23, 44, label, 12.5, "Heading", INK if active else MUTED)
            if active:
                self.line((x, 69), (end, 69), AMBER, 2.5)
            else:
                self.c.linkRect(label, f"part-{i}", (x - 6, HEIGHT - 57, end + 6, HEIGHT - 21),
                                relative=0, thickness=0)
        self.text(LEFT, 126, title, 33, "Heading", INK)
        self.text(LEFT, 158, intro, 15)

    def setup(self):
        self.page(1, "安装与首次设置",
                  "支持运行 macOS 13 或更高版本的 Apple 芯片和 Intel Mac。安装包已签名并通过 Apple 公证。")
        steps = [
            (204, "安装输入法", (
                "双击「安装 Retongue.pkg」，用管理员账户授权。",
                "安装时会在本机生成拼音和粤拼词表，请稍候。",
                "其他账户首次启用时会生成各自的词表。",
            )),
            (321, "在菜单栏选中 Retongue", (
                "点屏幕右上角的输入法菜单，选择 Retongue。",
                "若未显示，到「系统设置 → 键盘 → 文字输入」",
                "点「编辑」，点 ＋ 添加。必要时注销后重新登录。",
            )),
            (438, "跟随使用引导试打", (
                "点「选择语言」，中间的双箭头可交换输入和输出。",
                "点「保存并试用」，再点「运行示例」查看效果。",
                "最后点「完成」，就能在备忘录里试打了。",
            )),
        ]
        for i, (y, title, rows) in enumerate(steps, start=1):
            if i > 1:
                self.line((LEFT, y - 27), (418, y - 27))
            self.text(LEFT, y, f"0{i}", 18, "Latin", AMBER)
            self.text(84, y, title, 19, "Heading", INK, limit=422)
            self.lines(84, y + 28, *rows, limit=422, leading=22)

        self.box(452, 182, 344, 341, 17, BROWN)
        self.text(482, 213, "输入与输出", 19, "Heading", PAPER)
        self.text(650, 212, "简", 18, "Heading", HONEY, center=True)
        self.arrow(681, 200, 40, HONEY)
        self.arrow(721, 210, -40, HONEY)
        self.text(752, 212, "英", 18, "Heading", HONEY, center=True)
        self.lines(482, 237, "点「先用本机输入」，输入和输出相同，",
                   "选字后直接上屏。简繁互转按回车确认。",
                   "两种用法都只在本机处理，无需 API key。", color=PAPER, limit=774, leading=20)
        self.line((482, 291), (766, 291), "#805D48")
        self.text(482, 315, "选择翻译服务", 16, "Heading", HONEY)
        self.lines(482, 338, "已有 API key 时直接用已配置的云端服务，",
                   "不检测语言包。未配置时可填云端密钥，",
                   "或选「Apple 本地翻译」。本地翻译需要",
                   "macOS 15 及以上，语言包不会自动下载。", color=PAPER, limit=774, leading=20)
        self.text(482, 421, "选了本地，何时会自动切到云端？", 16, "Heading", HONEY)
        self.lines(482, 444, "如果系统或所选方向不支持本地翻译，",
                   "已有密钥时，Retongue 会自动切到对应的",
                   "云端服务，发送选好的文字和读音。",
                   "未配密钥时，会提示换方向或填 API key。", color=PAPER, limit=774, leading=20)

        self.line((LEFT, 542), (RIGHT, 542))
        self.text(LEFT, 584, "检查更新", 18, "Heading", AMBER)
        self.lines(158, 572, "在输入法菜单或设置底部点「检查更新…」，可手动查看 GitHub 上的正式版和预发布版。",
                   "有新版时可点「下载通用版」，Retongue 不会自动安装。升级前请先将正在输入的文字上屏。")
        self.c.showPage()

    def key(self, x, y, name):
        font = "Latin" if name.isascii() else "Heading"
        width = max(26, pdfmetrics.stringWidth(name, font, 13) + 15)
        self.box(x, y - 16, width, 23, 5, "#D8C8B5")
        self.box(x, y - 17, width, 22, 5, "#F4EADE")
        self.text(x + width / 2, y - 1, name, 13, font, INK, center=True)
        return x + width

    def typing(self):
        self.page(2, "试试中英混输",
                  "选择「简体中文 → 英文」，打开备忘录试打。常用英文和缩写可以直接夹在拼音里，前后都不用加空格。")
        self.box(LEFT, 180, RIGHT - LEFT, 100, 14, LIGHT)
        for x, label, caption, font, size in [
            (167, "wozaiyongGitHubxiedaima", "一口气打完，不用切换输入法", "Latin", 17),
            (416, "我在用GitHub写代码", "按回车翻译整句", "Heading", 20),
            (665, "I’m using GitHub to write code.", "译文完整出现后，再按回车上屏", "Latin", 15.5),
        ]:
            end = self.text(x, 223, label, size, font, INK, center=True)
            self.line((end + 3, 207), (end + 3, 227), AMBER, 1.5)
            self.text(x, 255, caption, 14, "Body", BODY, center=True)
        self.arrow(289, 217, 22, AMBER)
        self.arrow(524, 217, 20, AMBER)
        self.text(LEFT, 306, "纯中文输入 nihao，按空格选「你好」，停顿约半秒自动翻译。光标旁的小圆圈会在首段云端译文出现时消失。", 14, "Body", AMBER)

        self.text(LEFT, 345, "选字与确认", 19, "Heading", INK)
        self.text(442, 345, "输入或粘贴英文", 19, "Heading", INK)
        self.line((420, 328), (420, 554))
        for i, (keys, explanation) in enumerate([
            (("↑", "↓"), "移动高亮，按空格或候选序号选字。"),
            (("回车",), "立即翻译当前候选或已选好的原文。"),
            (("Shift", "+", "回车"), "保留原文上屏，翻译失败时也能用。"),
            (("Esc", "或", "退格"), "译完后恢复原文，暂停自动翻译。"),
            (("↓", "↑"), "云端译完后，换一种译法或回看上一种。"),
        ]):
            y = 377 + i * 31
            x = LEFT
            for name in keys:
                if name in ("+", "或"):
                    x = self.text(x + 1, y - 1, name, 12, "Heading", MUTED) + 5
                else:
                    x = self.key(x, y, name) + 5
            self.text(161, y, explanation, 13, limit=411)
        self.text(LEFT, 532, "纯中文选字后，按空格可立即翻译，译完再按可上屏。", 13, "Body", MUTED)
        self.text(LEFT, 553, "纯英文输入时空格分词。切换应用会确认光标处的文字。", 13, "Body", MUTED)

        self.key(442, 377, "Tab")
        self.text(493, 377, "保留英文原词，再接着打拼音。", 13)
        self.lines(442, 404, "输入 you，按空格选「有」，按 Tab 选英文 you。",
                   "也可以点候选栏末尾的英文原词。")
        self.text(442, 457, "提前复制 GitHub，打出「我在用」后按 ⌘V。", 14, "Heading", AMBER)
        self.lines(442, 481, "接着打「写代码」，按回车翻译整句。",
                   "还没开始组句时，⌘V 由当前应用正常处理。")
        self.text(442, 532, "想用粘贴的词开头？按 Control + Option + V，", 13, "Heading", AMBER)
        self.text(442, 553, "或在输入法菜单点「粘贴到当前句」，写完按回车。", 13, "Body", MUTED)

        self.line((LEFT, 570), (RIGHT, 570))
        self.text(LEFT, 595, "选区操作", 14, "Heading", AMBER)
        self.text(125, 595, "选中文字或按 ⌘A 全选。按住 Control + Option，按 P 云端润色，按 T 翻译。回车替换，Esc 取消。", 13)
        self.text(LEFT, 616, "切换语言", 14, "Heading", INK)
        self.text(125, 616, "Control + Option + 0 切换拼音和粤拼输入。切换输出用 1 简体、2 粤语、3 英文、4 繁体。", 13)
        self.c.showPage()

    def help(self):
        self.page(3, "服务、隐私与卸载",
                  "在输入法菜单选择云端场景。日常沟通、游戏用语、正式场合和轻松调侃都适用于翻译和润色。")
        self.line((420, 183), (420, 500))
        self.text(LEFT, 196, "云端服务与自定义接口", 17, "Heading", INK)
        self.lines(LEFT, 219, "从下拉菜单选服务商和模型，填入该厂商的 API key。",
                   "选「其他模型…」可填写模型 ID 或接入点 ID。",
                   "用「自定义」时填入 HTTPS 地址，接口格式可选",
                   "OpenAI Chat Completions、OpenAI Responses、",
                   "Anthropic Messages 或 Gemini generateContent。", limit=405, size=13.5, leading=18)
        self.text(LEFT, 319, "在首次引导和设置中编辑 API key", 17, "Heading", INK)
        self.lines(LEFT, 341, "⌘A 全选、⌘C 复制、⌘V 粘贴。也可右键点按，",
                   "或按住 Control 点按，选择「复制」或「粘贴」。",
                   "隐藏时仍会复制选中的明文。点眼睛图标可直接修改明文。",
                   "改好后点「保存并试用」或「保存设置」。", limit=405, size=13.5, leading=18)
        self.text(LEFT, 423, "隐私与密钥", 17, "Heading", INK)
        self.lines(LEFT, 445, "密钥按地址和接口格式分别保存在本机钥匙串。",
                   "云端翻译会发送选好的文字和读音。对选区执行",
                   "云端润色或翻译时会发送选中文字。不保存原文、",
                   "读音和译文，也不读取或发送密码框里的内容。", limit=405, size=13.5, leading=18)
        for y, question, answers in [
            (196, "如何下载 Apple 语言包？", (
                "选「Apple 本地翻译」后，缺少语言包时才会显示",
                "预计下载量和安装占用。点「下载语言包…」，",
                "再点「确认下载」或「取消」。已安装不重复下载。",
            )),
            (290, "如何移除语言包？", (
                "在「Retongue 设置…」中点「管理语言包…」，",
                "或到「系统设置 → 通用 → 语言与地区 → 翻译语言」。",
                "点目标语言旁的「移除」。语言包由系统共享。",
            )),
            (384, "要打开「推理」吗？", (
                "默认关闭。模型支持时会关闭推理或降低强度。",
                "开启后，翻译可能变慢，用量也会增加。",
            )),
            (460, "云端没有出现译文？", (
                "检查网络、模型和密钥，再点「测试连接」。",
                "测试只发送「你好」和 nihao，不会切换服务。",
            )),
        ]:
            self.text(444, y, question, 16, "Heading", AMBER)
            self.lines(444, y + 21, *answers, size=13.5, leading=18)
        self.box(LEFT, 518, RIGHT - LEFT, 86, 14, LIGHT)
        self.text(70, 568, "卸载", 20, "Heading", INK)
        self.line((139, 533), (139, 589), "#DDC39D")
        self.lines(164, 544, "先切换到其他输入法，再双击磁盘映像中的「卸载 Retongue」。点「卸载系统版…」，",
                   "按提示用管理员账户授权。这会移除这台 Mac 上所有用户共用的系统版，保留个人设置、",
                   "词库和钥匙串中的密钥。如果菜单里仍有 Retongue，请注销后重新登录。", leading=21)
        self.c.showPage()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("output", type=Path)
    parser.add_argument("version")
    args = parser.parse_args()
    register_fonts()
    args.output.parent.mkdir(parents=True, exist_ok=True)
    canvas = Canvas(str(args.output), pagesize=(WIDTH, HEIGHT), invariant=1, pageCompression=1)
    canvas.setTitle(f"Retongue 使用说明 · {args.version}")
    canvas.setAuthor("Retongue")
    canvas.setSubject("macOS 输入法的安装、使用与卸载")
    canvas.setCreator("Retongue")
    guide = Guide(canvas, args.version)
    guide.setup()
    guide.typing()
    guide.help()
    canvas.save()


if __name__ == "__main__":
    main()
