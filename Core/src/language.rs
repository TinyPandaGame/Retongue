#[derive(Clone, Copy, Default, PartialEq, Eq)]
pub(crate) enum Language {
    #[default]
    Mandarin,
    Cantonese,
    English,
}

impl Language {
    pub fn parse(s: &str) -> Option<Self> {
        Some(match s {
            "zh-Hans" => Self::Mandarin,
            "yue-Hant-HK" => Self::Cantonese,
            "en" => Self::English,
            _ => return None,
        })
    }
}

#[derive(Clone, PartialEq, Eq)]
pub(crate) struct Source {
    pub text: String,
    pub reading: String,
    pub from: Language,
    pub to: Language,
}
impl Default for Source {
    fn default() -> Self {
        Self {
            text: String::new(),
            reading: String::new(),
            from: Language::Mandarin,
            to: Language::English,
        }
    }
}
impl Source {
    pub fn prompt(&self) -> String {
        use Language::*;
        let from=match self.from {
            Mandarin=>"The text is Mandarin in Simplified Chinese. The reading is toneless Hanyu Pinyin.",
            Cantonese=>"The text is spoken Cantonese. The reading is Jyutping, usually without tones. Learners may mix up n- and l-.",
            English=>unreachable!("English input is not supported"),
        };
        let to=match self.to {
            English=>"Translate into contemporary American English. Use contractions, phrasal verbs and natural collocations. Never write word-for-word Chinglish.",
            Cantonese=>"Translate into colloquial Hong Kong Cantonese in Traditional characters, as people text friends. Use 係, 唔, 嘅, 喺, 哋, 咗 and sentence particles where natural. Never output Mandarin wording or formal written Chinese.",
            Mandarin=>"Translate into natural mainland Mandarin in Simplified Chinese. Leave no Cantonese wording. Avoid translationese.",
        };
        format!(
            "{}Source (line 1): {from}\nTarget (line 2 only): {to}",
            include_str!("prompt.txt")
        )
    }
}
