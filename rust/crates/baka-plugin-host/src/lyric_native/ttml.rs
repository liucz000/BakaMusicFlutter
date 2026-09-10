use super::*;
use std::collections::BTreeMap;
use xml::reader::{EventReader, XmlEvent};
#[derive(Default)]
struct Node {
    name: String,
    attrs: BTreeMap<String, String>,
    children: Vec<Node>,
    text: String,
}
impl Node {
    fn attr(&self, k: &str) -> Option<&str> {
        self.attrs.get(k).map(String::as_str)
    }
    fn all_text(&self) -> String {
        if self.name == "#text" {
            return self.text.clone();
        }
        self.children.iter().map(Node::all_text).collect()
    }
    fn descendants<'a>(&'a self, name: &str, out: &mut Vec<&'a Node>) {
        for n in &self.children {
            if n.name == name {
                out.push(n);
            }
            n.descendants(name, out);
        }
    }
}
fn document(raw: &str) -> Result<Node, String> {
    // No external entity fetching; reject DTDs rather than expand untrusted entities.
    if raw.contains("<!DOCTYPE") || raw.contains("<!ENTITY") {
        return Err("TTML DTD is not supported".into());
    }
    let mut stack = vec![Node::default()];
    let mut count = 0;
    for event in EventReader::from_str(raw) {
        match event.map_err(|e| format!("TTML: {e}"))? {
            XmlEvent::StartElement {
                name, attributes, ..
            } => {
                count += 1;
                if count > 100_000 || stack.len() > 128 {
                    return Err("TTML structure limit exceeded".into());
                }
                stack.push(Node {
                    name: name.local_name,
                    attrs: attributes
                        .into_iter()
                        .map(|a| (a.name.local_name, a.value))
                        .collect(),
                    ..Default::default()
                });
            }
            XmlEvent::Characters(text) | XmlEvent::CData(text) | XmlEvent::Whitespace(text) => {
                stack.last_mut().unwrap().children.push(Node {
                    name: "#text".into(),
                    text,
                    ..Default::default()
                });
            }
            XmlEvent::EndElement { .. } => {
                let n = stack.pop().ok_or("TTML unbalanced tree")?;
                stack
                    .last_mut()
                    .ok_or("TTML missing root")?
                    .children
                    .push(n);
            }
            _ => {}
        }
    }
    stack.pop().ok_or("TTML missing document".into())
}
fn clean(s: &str) -> String {
    if s.contains(['\n', '\r', '\t']) {
        s.split_whitespace().collect::<Vec<_>>().join(" ")
    } else {
        s.to_owned()
    }
}
fn interval(n: &Node, parent: (i64, i64)) -> (i64, i64) {
    let a = n.attr("begin").and_then(formats::time).unwrap_or(parent.0);
    let b = n
        .attr("end")
        .and_then(formats::time)
        .or_else(|| n.attr("dur").and_then(formats::time).map(|d| a + d))
        .unwrap_or(parent.1);
    (a, b.max(a))
}
fn contents(n: &Node, l: &mut Line, bg: &mut Vec<Line>, range: (i64, i64)) {
    for child in &n.children {
        if child.name == "#text" {
            if child.text.contains('\n') && child.text.trim().is_empty() {
                continue;
            }
            let text = clean(&child.text);
            l.lrc.push_str(&text);
            if text.trim().is_empty() {
                if let Some(w) = l.words.last_mut() {
                    w.text.push_str(&text);
                }
            }
            continue;
        }
        let role = child.attr("role").unwrap_or("");
        if role == "x-bg" {
            let mut b = parse_line(child, range).0;
            b.is_bg = true;
            b.is_duet = l.is_duet;
            formats::strip_edges(&mut b);
            bg.push(b);
            continue;
        }
        if role == "x-translation" || role == "x-roman" || role == "x-romanization" {
            let (sub, _) = parse_line(child, range);
            if role == "x-translation" {
                l.translation = Some(sub.lrc);
            } else {
                l.romanization = Some(sub.lrc);
                l.romanization_words = sub.words;
                l.has_romanization_word_timeline = !l.romanization_words.is_empty();
            }
            continue;
        }
        if child.attr("ruby") == Some("container") {
            let mut spans = Vec::new();
            child.descendants("span", &mut spans);
            let base = spans
                .iter()
                .find(|n| n.attr("ruby") == Some("base"))
                .map(|n| clean(&n.all_text()))
                .unwrap_or_default();
            let mut ruby = Vec::new();
            for node in &spans {
                if node.attr("ruby") == Some("text") {
                    let (a, b) = interval(node, range);
                    ruby.push(word(&clean(&node.all_text()), a, b, ruby.len()));
                }
            }
            let (a, b) = if ruby.is_empty() {
                interval(child, range)
            } else {
                (
                    (ruby[0].start_time * 1000.) as i64,
                    (ruby.last().unwrap().end_time * 1000.) as i64,
                )
            };
            let mut w = word(&base, a, b, l.words.len());
            w.ruby = ruby;
            l.lrc.push_str(&base);
            l.words.push(w);
            continue;
        }
        if child.attr("begin").is_some() {
            let (a, b) = interval(child, range);
            let text = clean(&child.all_text());
            l.lrc.push_str(&text);
            l.words.push(word(&text, a, b, l.words.len()));
        } else {
            contents(child, l, bg, range);
        }
    }
}
fn parse_line(n: &Node, parent: (i64, i64)) -> (Line, Vec<Line>) {
    let range = interval(n, parent);
    let mut l = line(String::new(), range.0, range.1, vec![]);
    l.structured = true;
    l.explicit_end = n.attr("end").is_some() || n.attr("dur").is_some();
    let mut bg = Vec::new();
    contents(n, &mut l, &mut bg, range);
    l.lrc = l.lrc.trim().to_owned();
    if l.words.is_empty() && !l.lrc.is_empty() && n.attr("begin").is_some() {
        l.words.push(word(&l.lrc, range.0, range.1, 0));
    }
    l.has_word_timeline = !l.words.is_empty();
    if n.attr("begin").is_none() {
        if let Some(w) = l.words.first() {
            l.time = w.start_time;
        }
    }
    if !l.explicit_end {
        if let Some(w) = l.words.last() {
            l.end_time = w.end_time;
        }
    }
    l.duration = (l.end_time - l.time).max(0.);
    (l, bg)
}
pub(super) fn parse(raw: &str) -> Result<Vec<Line>, String> {
    let doc = document(raw)?;
    let mut bodies = Vec::new();
    doc.descendants("body", &mut bodies);
    let mut out = Vec::new();
    let mut ids = Vec::new();
    let mut first_agent = None;
    for body in bodies {
        let mut paragraphs = Vec::new();
        body.descendants("p", &mut paragraphs);
        for p in paragraphs {
            let (mut l, mut bg) = parse_line(p, (0, 3000));
            if let Some(agent) = p.attr("agent") {
                if first_agent.is_none() {
                    first_agent = Some(agent.to_owned());
                }
                l.is_duet = agent != "v1" && first_agent.as_deref() != Some(agent);
            }
            for b in &mut bg {
                b.is_duet = l.is_duet;
            }
            ids.push((p.attr("key").unwrap_or("").to_owned(), out.len()));
            if !l.lrc.is_empty() {
                out.push(l);
            }
            out.extend(bg);
        }
    }
    // Apple/iTunes sidecar secondary fields, matched by key rather than list order.
    for (name, roman) in [("translation", false), ("transliteration", true)] {
        let mut containers = Vec::new();
        doc.descendants(name, &mut containers);
        for container in containers {
            let mut texts = Vec::new();
            container.descendants("text", &mut texts);
            for text in texts {
                if let Some(key) = text.attr("for") {
                    if let Some((_, index)) = ids.iter().find(|(id, _)| id == key) {
                        if let Some(l) = out.get_mut(*index) {
                            let (sub, _) = parse_line(
                                text,
                                ((l.time * 1000.) as i64, (l.end_time * 1000.) as i64),
                            );
                            if roman {
                                l.romanization =
                                    Some(sub.lrc.split_whitespace().collect::<Vec<_>>().join(" "));
                                l.romanization_words = sub.words;
                                l.has_romanization_word_timeline = !l.romanization_words.is_empty();
                            } else {
                                l.translation = Some(sub.lrc);
                            }
                        }
                    }
                }
            }
        }
    }
    out.sort_by(|a, b| a.time.total_cmp(&b.time));
    let mut roots = Vec::new();
    doc.descendants("tt", &mut roots);
    let word_mode = roots.iter().any(|n| n.attr("timing") == Some("Word"))
        || out.iter().any(|l| l.words.len() > 1);
    for (i, l) in out.iter_mut().enumerate() {
        l.index = i;
        l.has_word_timeline = word_mode && l.words.iter().any(|w| w.end_time > w.start_time);
        for (word, roman) in l.words.iter_mut().zip(&l.romanization_words) {
            word.roman_word = Some(roman.text.trim().into());
        }
        l.romanization_words.clear();
        l.has_romanization_word_timeline = false;
    }
    Ok(out)
}
