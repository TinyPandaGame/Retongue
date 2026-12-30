// Same curated terms and syllables as RetongueRime/EnglishSpelling and Pinyin.
// Restrict automatic splitting to known words and contiguous ASCII letters.
const WORDS:&str="api app bug chatgpt claude code copilot codex css debug deepseek demo docker email gemini git github gmail google gpt hello html http https ios ipad iphone java javascript json kimi linux mac macos openai pdf pr python readme retongue sdk sql swift test url usb web wifi windows world chat hi like love name nice ok please thanks time gitlab macbook xcode wechat youtube cursor vscode unity apple android figma notion slack zoom applewatch tiktok chrome english meeting project prompt review design game update server excel word ppt markdown teams discord telegram whatsapp claudecode you women ai ui ux cpu gpu openapi";
const SPELLINGS:&str="a ai an ang ao e ei en eng er o ou ba bai ban bang bao bei ben beng bi bian biao bie bin bing bo bu pa pai pan pang pao pei pen peng pi pian piao pie pin ping po pu ma mai man mang mao me mei men meng mi mian miao mie min ming miu mo mou mu fa fan fang fei fen feng fo fou fu da dai dan dang dao de dei den deng di dia dian diao die ding diu dong dou du duan dui dun duo ta tai tan tang tao te teng ti tian tiao tie ting tong tou tu tuan tui tun tuo na nai nan nang nao ne nei nen neng ni nian niang niao nie nin ning niu nong nou nu nuan nuo nv nve la lai lan lang lao le lei leng li lia lian liang liao lie lin ling liu lo long lou lu luan lun luo lv lve ga gai gan gang gao ge gei gen geng gong gou gu gua guai guan guang gui gun guo ka kai kan kang kao ke ken keng kong kou ku kua kuai kuan kuang kui kun kuo ha hai han hang hao he hei hen heng hong hou hu hua huai huan huang hui hun huo ji jia jian jiang jiao jie jin jing jiong jiu ju juan jue jun qi qia qian qiang qiao qie qin qing qiong qiu qu quan que qun xi xia xian xiang xiao xie xin xing xiong xiu xu xuan xue xun zha zhai zhan zhang zhao zhe zhei zhen zheng zhi zhong zhou zhu zhua zhuai zhuan zhuang zhui zhun zhuo cha chai chan chang chao che chen cheng chi chong chou chu chua chuai chuan chuang chui chun chuo sha shai shan shang shao she shei shen sheng shi shou shu shua shuai shuan shuang shui shun shuo ran rang rao re ren reng ri rong rou ru rua ruan rui run ruo za zai zan zang zao ze zei zen zeng zi zong zou zu zuan zui zun zuo ca cai can cang cao ce cen ceng ci cong cou cu cuan cui cun cuo sa sai san sang sao se sen seng si song sou su suan sui sun suo ya yan yang yao ye yi yin ying yo yong you yu yuan yue yun wa wai wan wang wei wen weng wo wu";
fn syllable(part: &str) -> bool {
    SPELLINGS.split_ascii_whitespace().any(|v| v == part)
}
fn full_pinyin(s: &str) -> bool {
    let mut ok = [false; 81];
    ok[0] = true;
    for i in 0..s.len() {
        if ok[i] {
            for j in i + 1..=s.len().min(i + 6) {
                if syllable(&s[i..j]) {
                    ok[j] = true;
                }
            }
        }
    }
    ok[s.len()]
}
pub fn known(s: &str) -> bool {
    WORDS
        .split_ascii_whitespace()
        .any(|w| w.eq_ignore_ascii_case(s))
}
pub fn split(raw: &str) -> Option<(usize, bool)> {
    if !(4..=80).contains(&raw.len()) || !raw.bytes().all(|c| c.is_ascii_alphabetic()) {
        return None;
    }
    let lower = raw.to_ascii_lowercase();
    if WORDS
        .split_ascii_whitespace()
        .chain(["application", "chatting", "machine"])
        .any(|s| s.starts_with(&lower))
    {
        return None;
    }
    for n in 2..=6.min(raw.len() - 2) {
        let i = raw.len() - n;
        let word = &raw[..i];
        if (known(word) || word.bytes().all(|b| b.is_ascii_uppercase()))
            && syllable(&raw[i..])
            && (word != &lower[..i] || !full_pinyin(word))
        {
            return Some((i, false));
        }
    }
    for n in (2..=12.min(raw.len() - 2)).rev() {
        let i = raw.len() - n;
        if known(&raw[i..])
            && (raw[i..] != lower[i..] || (n >= 3 && !full_pinyin(&lower)))
            && full_pinyin(&raw[..i])
        {
            return Some((i, true));
        }
    }
    None
}
