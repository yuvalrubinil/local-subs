"""Prompt template, sampling settings and languages for Hy-MT2 (7B / 1.8B).

Source: the tencent/Hy-MT2-7B-GGUF model card. The model has no system prompt.
Language names must be full names: English names in the English prompt,
Chinese names in the Chinese prompt.
"""

import re
from dataclasses import dataclass


@dataclass(frozen=True)
class Language:
    code: str
    name: str  # English name, used in the English prompt
    name_zh: str  # Chinese name, used in the Chinese prompt


_LANGS = [
    ("zh", "Chinese", "中文"),
    ("en", "English", "英语"),
    ("fr", "French", "法语"),
    ("pt", "Portuguese", "葡萄牙语"),
    ("es", "Spanish", "西班牙语"),
    ("ja", "Japanese", "日语"),
    ("tr", "Turkish", "土耳其语"),
    ("ru", "Russian", "俄语"),
    ("ar", "Arabic", "阿拉伯语"),
    ("ko", "Korean", "韩语"),
    ("th", "Thai", "泰语"),
    ("it", "Italian", "意大利语"),
    ("de", "German", "德语"),
    ("vi", "Vietnamese", "越南语"),
    ("ms", "Malay", "马来语"),
    ("id", "Indonesian", "印尼语"),
    ("tl", "Filipino", "菲律宾语"),
    ("hi", "Hindi", "印地语"),
    ("zh-Hant", "Traditional Chinese", "繁体中文"),
    ("pl", "Polish", "波兰语"),
    ("cs", "Czech", "捷克语"),
    ("nl", "Dutch", "荷兰语"),
    ("km", "Khmer", "高棉语"),
    ("my", "Burmese", "缅甸语"),
    ("fa", "Persian", "波斯语"),
    ("gu", "Gujarati", "古吉拉特语"),
    ("ur", "Urdu", "乌尔都语"),
    ("te", "Telugu", "泰卢固语"),
    ("mr", "Marathi", "马拉地语"),
    ("he", "Hebrew", "希伯来语"),
    ("bn", "Bengali", "孟加拉语"),
    ("ta", "Tamil", "泰米尔语"),
    ("uk", "Ukrainian", "乌克兰语"),
    ("bo", "Tibetan", "藏语"),
    ("kk", "Kazakh", "哈萨克语"),
    ("mn", "Mongolian", "蒙古语"),
    ("ug", "Uyghur", "维吾尔语"),
    ("yue", "Cantonese", "粤语"),
]

LANGUAGES: dict[str, Language] = {code: Language(code, n, z) for code, n, z in _LANGS}
_BY_LOWER = {code.lower(): lang for code, lang in LANGUAGES.items()}
# Common aliases clients may send (e.g. Stremio uses ISO 639-2 codes).
_ALIASES = {
    "iw": "he", "heb": "he", "eng": "en", "fre": "fr", "fra": "fr", "por": "pt",
    "spa": "es", "jpn": "ja", "tur": "tr", "rus": "ru", "ara": "ar", "kor": "ko",
    "tha": "th", "ita": "it", "ger": "de", "deu": "de", "vie": "vi", "may": "ms",
    "msa": "ms", "ind": "id", "fil": "tl", "hin": "hi", "pol": "pl", "cze": "cs",
    "ces": "cs", "dut": "nl", "nld": "nl", "khm": "km", "bur": "my", "mya": "my",
    "per": "fa", "fas": "fa", "guj": "gu", "urd": "ur", "tel": "te", "mar": "mr",
    "ben": "bn", "tam": "ta", "ukr": "uk", "tib": "bo", "bod": "bo", "kaz": "kk",
    "mon": "mn", "uig": "ug", "chi": "zh", "zho": "zh", "zh-cn": "zh",
    "zh-hans": "zh", "zh-tw": "zh-Hant", "zh-hk": "zh-Hant", "pt-br": "pt",
    "pob": "pt",
}

# Three-letter code per language, as Stremio and OpenSubtitles label subtitles.
ISO639_2: dict[str, str] = {"zh-Hant": "zht", "pt": "por", "yue": "yue"}
for _alias, _code in _ALIASES.items():
    if len(_alias) == 3:
        ISO639_2.setdefault(_code, _alias)

_CHINESE = {"zh", "zh-Hant", "yue"}

SAMPLING = {
    "temperature": 0.7,
    "top_p": 0.6,
    "top_k": 20,
    "repeat_penalty": 1.05,
}


DELIMITER = "|||"
_DELIMITER_SPLIT = re.compile(r"\s*\|\|\|\s*")


def resolve_language(code: str) -> Language | None:
    key = code.strip().lower().replace("_", "-")
    if key in _ALIASES:
        return LANGUAGES[_ALIASES[key]]
    return _BY_LOWER.get(key)


def build_prompt(text: str, target: Language, source: Language | None = None) -> str:
    """Default-translation prompt from the model card.

    The Chinese prompt is used when Chinese is the source or target language.
    """
    if _use_chinese(target, source):
        return (
            f"将以下文本翻译为{target.name_zh}，"
            f"注意只需要输出翻译后的结果，不要额外解释：\n\n{text}"
        )
    return (
        f"Translate the following text into {target.name}. Note that you should "
        f"only output the translated result without any additional explanation:\n\n{text}"
    )


def _use_chinese(target: Language, source: Language | None) -> bool:
    return target.code in _CHINESE or (source is not None and source.code in _CHINESE)


def build_batch_prompt(texts: list[str], target: Language, source: Language | None = None) -> str:
    """"Delimiters" prompt from the model card: several consecutive segments in one request,
    separated by DELIMITER, so each is translated with its neighbours in view."""
    body = f"\n{DELIMITER}\n".join(texts)
    if _use_chinese(target, source):
        return (
            f"请将以下文本准确翻译为{target.name_zh}。\n"
            "你必须在译文中保留等量的分隔符，绝对不可遗漏、转义或翻译该符号，并注意分隔符的位置。"
            f"\n\n{body}"
        )
    return (
        f"Please accurately translate the following text into {target.name}.\n"
        "You must retain the exact same number of delimiters in the translation. Strictly do not "
        "omit, escape, or translate these symbols, and pay close attention to their placement."
        f"\n\n{body}"
    )


def split_batch(output: str, count: int) -> list[str] | None:
    """The segments of a batch translation, or None if the model did not keep the delimiters."""
    parts = [p.strip() for p in _DELIMITER_SPLIT.split(output.strip())]
    if len(parts) != count or not all(parts):
        return None
    return parts


def build_context_prompt(
    text: str, background: list[str], target: Language, source: Language | None = None
) -> str:
    """"Background information" prompt from the model card: one segment, with the
    surrounding segments given as context only."""
    context = "\n".join(background)
    if _use_chinese(target, source):
        return (
            f"【背景信息】\n{context}\n\n"
            f"请结合背景信息将以下文本翻译为{target.name_zh}。\n\n【待翻译文本】\n{text}"
        )
    return (
        f"[Background Information]\n{context}\n\n"
        f"Please translate the following text into {target.name}, taking the provided "
        f"background information into consideration.\n\n[Source Text]\n{text}"
    )
