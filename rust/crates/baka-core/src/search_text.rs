use std::collections::HashMap;
use std::sync::OnceLock;

pub fn fold(text: &str) -> String {
    simplified(text).to_lowercase()
}

pub fn simplified(text: &str) -> String {
    static CHARACTERS: OnceLock<HashMap<char, char>> = OnceLock::new();
    let characters = CHARACTERS.get_or_init(|| {
        include_str!("../data/TSCharacters.txt")
            .lines()
            .filter_map(|line| {
                let (traditional, simplified) = line.split_once('\t')?;
                Some((traditional.chars().next()?, simplified.chars().next()?))
            })
            .collect()
    });
    text.chars()
        .map(|character| characters.get(&character).copied().unwrap_or(character))
        .collect()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn scripts_and_mixed_input_share_search_keys() {
        for (traditional, simplified) in [
            ("愛樂之城 周杰倫 葉惠美", "爱乐之城 周杰伦 叶惠美"),
            ("後來 頭髮 發現 臺灣 鬱悶", "后来 头发 发现 台湾 郁闷"),
            ("愛乐之城 LIVE 100%_", "爱乐之城 live 100%_"),
        ] {
            assert_eq!(fold(traditional), fold(simplified));
            assert_eq!(fold(&fold(traditional)), fold(traditional));
        }
    }

    #[test]
    fn partial_terms_match_without_changing_display_text() {
        let title = "頭髮裡的愛與樂";
        for query in ["髮", "发", "爱与乐", "愛与樂"] {
            assert!(fold(title).contains(&fold(query)));
        }
        assert_eq!(title, "頭髮裡的愛與樂");
        assert_eq!(fold("🎵 カタカナ Café"), "🎵 カタカナ café");
    }
}
