//! Parse peer capability metadata once, as a complete JSON object. Unknown
//! values are accepted but cannot be mistaken for top-level capabilities.

use std::collections::BTreeMap;

const MAX_BYTES: usize = 64 * 1024;
const MAX_DEPTH: usize = 16;

pub(crate) enum Value {
    Null,
    Bool(bool),
    Number(Option<i64>),
    String(String),
    Array(Vec<Value>),
    Object(BTreeMap<String, Value>),
}

pub(crate) type Additions = BTreeMap<String, Value>;

pub(crate) fn parse(input: &str) -> Option<Additions> {
    if input.len() > MAX_BYTES {
        return None;
    }
    let mut parser = Parser {
        text: input,
        pos: 0,
    };
    let Value::Object(object) = parser.value(0)? else {
        return None;
    };
    parser.whitespace();
    (parser.pos == input.len()).then_some(object)
}

pub(crate) fn privacy_keys(additions: &Additions) -> Vec<String> {
    let Some(Value::Array(values)) = additions.get("supported_privacy_mode_impl") else {
        return Vec::new();
    };
    let mut keys = Vec::new();
    for value in values {
        let Value::Array(pair) = value else { continue };
        let Some(Value::String(key)) = pair.first() else {
            continue;
        };
        let key = key.chars().take(64).collect::<String>();
        if !key.is_empty() && !key.chars().any(char::is_control) && !keys.contains(&key) {
            keys.push(key);
            if keys.len() == 8 {
                break;
            }
        }
    }
    keys
}

struct Parser<'a> {
    text: &'a str,
    pos: usize,
}

impl Parser<'_> {
    fn peek(&self) -> Option<u8> {
        self.text.as_bytes().get(self.pos).copied()
    }

    fn accept(&mut self, byte: u8) -> bool {
        if self.peek() != Some(byte) {
            return false;
        }
        self.pos += 1;
        true
    }

    fn whitespace(&mut self) {
        while matches!(self.peek(), Some(b' ' | b'\t' | b'\r' | b'\n')) {
            self.pos += 1;
        }
    }

    fn literal(&mut self, literal: &str, value: Value) -> Option<Value> {
        if !self.text.get(self.pos..)?.starts_with(literal) {
            return None;
        }
        self.pos += literal.len();
        Some(value)
    }

    fn value(&mut self, depth: usize) -> Option<Value> {
        if depth > MAX_DEPTH {
            return None;
        }
        self.whitespace();
        match self.peek()? {
            b'{' => self.object(depth + 1).map(Value::Object),
            b'[' => self.array(depth + 1).map(Value::Array),
            b'"' => self.string().map(Value::String),
            b't' => self.literal("true", Value::Bool(true)),
            b'f' => self.literal("false", Value::Bool(false)),
            b'n' => self.literal("null", Value::Null),
            b'-' | b'0'..=b'9' => self.number().map(Value::Number),
            _ => None,
        }
    }

    fn object(&mut self, depth: usize) -> Option<Additions> {
        self.pos += 1; // opening brace
        let mut object = BTreeMap::new();
        self.whitespace();
        if self.accept(b'}') {
            return Some(object);
        }
        loop {
            self.whitespace();
            let key = self.string()?;
            self.whitespace();
            if !self.accept(b':') {
                return None;
            }
            if object.insert(key, self.value(depth)?).is_some() {
                return None;
            }
            self.whitespace();
            if self.accept(b'}') {
                return Some(object);
            }
            if !self.accept(b',') {
                return None;
            }
        }
    }

    fn array(&mut self, depth: usize) -> Option<Vec<Value>> {
        self.pos += 1; // opening bracket
        let mut items = Vec::new();
        self.whitespace();
        if self.accept(b']') {
            return Some(items);
        }
        loop {
            items.push(self.value(depth)?);
            self.whitespace();
            if self.accept(b']') {
                return Some(items);
            }
            if !self.accept(b',') {
                return None;
            }
        }
    }

    fn digits(&mut self) -> bool {
        let start = self.pos;
        while matches!(self.peek(), Some(b'0'..=b'9')) {
            self.pos += 1;
        }
        self.pos > start
    }

    fn number(&mut self) -> Option<Option<i64>> {
        let start = self.pos;
        self.accept(b'-');
        if !self.accept(b'0') && !self.digits() {
            return None;
        }
        if self.accept(b'.') && !self.digits() {
            return None;
        }
        if self.accept(b'e') || self.accept(b'E') {
            if !self.accept(b'+') {
                self.accept(b'-');
            }
            if !self.digits() {
                return None;
            }
        }
        Some(self.text.get(start..self.pos)?.parse().ok())
    }

    fn code_unit(&mut self) -> Option<u16> {
        let digits = self.text.get(self.pos..self.pos + 4)?;
        if !digits.bytes().all(|byte| byte.is_ascii_hexdigit()) {
            return None;
        }
        let code = u16::from_str_radix(digits, 16).ok()?;
        self.pos += 4;
        Some(code)
    }

    fn unicode(&mut self) -> Option<char> {
        let first = self.code_unit()?;
        if (0xD800..=0xDBFF).contains(&first) {
            if !self.accept(b'\\') || !self.accept(b'u') {
                return None;
            }
            let second = self.code_unit()?;
            if !(0xDC00..=0xDFFF).contains(&second) {
                return None;
            }
            return char::from_u32(
                0x10000 + ((u32::from(first) - 0xD800) << 10) + u32::from(second) - 0xDC00,
            );
        }
        char::from_u32(first.into())
    }

    fn string(&mut self) -> Option<String> {
        if !self.accept(b'"') {
            return None;
        }
        let mut piece = self.pos;
        let mut value = String::new();
        loop {
            match self.peek()? {
                b'"' => {
                    value.push_str(self.text.get(piece..self.pos)?);
                    self.pos += 1;
                    return Some(value);
                }
                b'\\' => {
                    value.push_str(self.text.get(piece..self.pos)?);
                    self.pos += 1;
                    let escape = self.peek()?;
                    self.pos += 1;
                    value.push(match escape {
                        b'"' | b'\\' | b'/' => escape.into(),
                        b'b' => '\u{8}',
                        b'f' => '\u{c}',
                        b'n' => '\n',
                        b'r' => '\r',
                        b't' => '\t',
                        b'u' => self.unicode()?,
                        _ => return None,
                    });
                    piece = self.pos;
                }
                0..=0x1f => return None,
                _ => self.pos += 1,
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn known_keys_are_top_level_and_unknown_json_remains_compatible() {
        let parsed = parse(
            r#"{"other":[{"is_installed":false,"emoji":"\uD83D\uDE42"},1.2e-3],
            "is_installed":true,"supported_privacy_mode_impl":[["privacy_mode_impl_mag","x"]]}"#,
        )
        .unwrap();
        assert!(matches!(
            parsed.get("is_installed"),
            Some(Value::Bool(true))
        ));
        assert_eq!(privacy_keys(&parsed), ["privacy_mode_impl_mag"]);
        let nested =
            parse(r#"{"text":"\"is_installed\":true","unknown":{"is_installed":true}}"#).unwrap();
        assert!(!nested.contains_key("is_installed"));
    }

    #[test]
    fn malformed_objects_never_publish_partial_capabilities() {
        for malformed in [
            r#"{"is_installed":true}tail"#,
            r#"{"is_installed":truefalse}"#,
            r#"{"is_installed":true,}"#,
            r#"{"is_installed":true,"\u0069s_installed":false}"#,
            r#"{"is_installed":true,"unknown":+9}"#,
            r#"{"is_installed":true,"unknown":"\uD800"}"#,
            r#"{"is_installed":true,"unknown":"\u+041"}"#,
            r#"{"is_installed":true,"unknown":[05]}"#,
        ] {
            assert!(parse(malformed).is_none(), "{malformed}");
        }
        assert!(parse(&" ".repeat(MAX_BYTES + 1)).is_none());
        let deep = format!("{{\"unknown\":{}0{}}}", "[".repeat(32), "]".repeat(32));
        assert!(parse(&deep).is_none());
    }
}
