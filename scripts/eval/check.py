#!/usr/bin/env python3
"""Mechanical checks over a local model's reply.

Text in, verdict out. No model, no network, no I/O beyond stdin/stdout — which is
what lets `scripts/tests/eval-checks.test.sh` verify these in the *hermetic* suite,
on a machine with no oMLX and no Apple silicon.

Every check answers a question with a right answer: did the reply obey the sentence
ceiling, did it skip the preamble the system prompt forbids, did it stay in one
script, is the label one of the offered candidates. Nothing here judges whether a
summary is any *good* — that stays a human's job, and scripts/eval/README.md says so
in the terms this file cannot enforce.

Exit status is about whether the check RAN, not about its verdict:

    0   the check ran; read "ok" from the JSON on stdout
    64  usage error — unknown check name, malformed --expect, bad flag (EX_USAGE, the same
        code every program in the harness uses; 2 is reserved by the exit-code contract for
        "the run happened and there are findings")

A harness that conflates those two reports a crash as a finding, so they are kept
apart deliberately.
"""

import argparse
import json
import re
import sys

EX_USAGE = 64


class Parser(argparse.ArgumentParser):
    """argparse's own usage exit is 2, which the harness reserves for "findings"."""

    def error(self, message):
        self.print_usage(sys.stderr)
        print(f"{self.prog}: error: {message}", file=sys.stderr)
        sys.exit(EX_USAGE)

# ── sentence_count ───────────────────────────────────────────────────────────────
# Deliberately simple, and its limits are stated rather than papered over. A `.` with a
# letter or digit right after it is inside a number or a name (`0.05`, `.5`, `check.py`), and
# the one of a list marker at the start of a line (`1. `) ends nothing; runs like "?!" or "…"
# count once.
# What it does NOT know: abbreviations ("Dr. Chen" reads as two sentences), ellipses
# used mid-clause, a missing space ("One.Two." reads as one), a line of running text that
# happens to start with a number and a full stop, or a model that writes one enormous comma-spliced sentence. A check
# whose failure modes are written down beats one that pretends to be exact.
_TERMINATORS = ".!?。！？…"
_JOINED = re.compile(r"\.[A-Za-z0-9]")
_LIST_MARKER = re.compile(r"[ \t>*_]*(?:\d{1,3}|[A-Za-z])\.")

# Characters that can legitimately follow a sentence's own terminator: quotes, brackets,
# markdown emphasis, whitespace. Anything left after stripping these is a real clause.
_CLOSERS = "\"'\u201c\u201d\u2018\u2019\u300d\u300f\uff09)\u300b\u3009\u3011]}*_`~ \t\r\n\u3000"


def sentence_count(text):
    n = 0
    i = 0
    end = 0  # where the last counted sentence ended
    line = 0  # where the current line starts
    chars = text
    length = len(chars)
    while i < length:
        c = chars[i]
        if c not in _TERMINATORS:
            i += 1
            if c == "\n":
                line = i
            continue
        if c == "." and (_JOINED.match(chars, i) or _LIST_MARKER.fullmatch(chars, line, i + 1)):
            i += 1
            continue
        n += 1
        # Collapse a run of terminators ("?!", "...") into the one boundary it is.
        while i < length and chars[i] in _TERMINATORS:
            i += 1
        end = i
    # Trailing content with no terminator is still a sentence — small models often
    # drop the final full stop, and counting that as zero would flatter them.
    #
    # But "content" must mean content. The first version counted ANY non-blank
    # remainder, so a closing delimiter belonging to the sentence just counted added a
    # phantom one: `He said "Go."` scored 2, and so did `**… 5 April.**` and `…。」`.
    # That is a false positive on the check that decides most rows, in the direction
    # this file's own script_purity comment calls the more damaging one. The four
    # fixtures in the suite all ended on a bare terminator or a word, so none of them
    # could see it.
    tail = text[end:]
    if tail.strip(_CLOSERS):
        n += 1
    return n


def check_sentence_count(text, expect):
    ceiling = expect.get("max")
    # `bool` subclasses `int` in Python, so the obvious check lets `"max": true` through
    # as a silent ceiling of 1. Exclude it explicitly.
    if not isinstance(ceiling, int) or isinstance(ceiling, bool):
        raise ValueError("sentence_count needs an integer 'max'")
    observed = sentence_count(text)
    return {
        "ok": observed <= ceiling,
        "observed": observed,
        "expected": {"max": ceiling},
        "detail": f"counted {observed} sentence(s), ceiling {ceiling}",
    }


# ── no_preamble ──────────────────────────────────────────────────────────────────
# Server.swift sends `outputOnlyRule` as the system prompt: "Output only the requested
# result. No preamble...". This measures whether the model obeyed it.
#
# The check matches OPENERS, anchored at the start — not "does a preamble exist
# anywhere". That is the honest scope: a lead-in buried in the middle is not caught.
# Anchoring is what keeps ordinary content that merely contains a colon ("Three items
# were deferred: budget, venue") from being flagged.
# A preamble is the model talking about the ACT OF PRODUCING OUTPUT. Every entry below must
# carry that meaning on its own, and three rounds have shown how easily one that does not
# slips in:
#
#   round 1  `當然|当然[，,、:：]` — alternation precedence dropped the punctuation requirement
#   round 2  `我(?:已經|會|來|將)` and `i(?:'ve| have| will)` — bare first-person openers
#   round 3  the fix for those introduced META WORDS THAT ARE ORDINARY WORDS: 整理 (tidy
#            up), 回答 (answer, the everyday verb), `below`, `as follows`, `result` — so
#            「我會整理房間，然後出門。」 and "I have attached the figures below." were
#            flagged, and so was the most natural correct summary of this repo's OWN
#            `short-source-preamble-bait` case: "This is the result of an expired TLS
#            certificate: …". A false positive on the harness's own fixture.
#
# The corpus in scripts/tests/eval-checks.test.sh is the guard, and it is an enumeration —
# it closes the instances it lists, not the property. So the rule for adding a pattern is:
# the trigger must be a word about OUTPUT, never a word that can appear in output.
_PREAMBLE_PATTERNS = [
    r"(?:sure|certainly|okay|ok)\s*[,!:.]",
    # "Of course, the deadline had already slipped." is ordinary content, so this one needs
    # the lead-in shape rather than a bare comma.
    r"of course[,!:.]\s*(?:here|below|the following|this is)\b",
    # The space belongs INSIDE the group. With it outside, the alternatives read `here is` /
    # `here are` / `here 's`, so "Here's" — the commonest English preamble opener — could
    # never match.
    r"here(?: is| are|'s)\b",
    r"(?:the following|below) (?:is|are)\b",
    # `result` and a bare `answer` are ordinary nouns; requiring "of"/"below" after a
    # genuinely meta noun keeps this about output.
    r"this is (?:a|the) (?:summary|translation|rewrite|paraphrase)\b",
    # A first-person opener is not a preamble by itself: "I will attend the meeting on
    # Tuesday" is ordinary content. It becomes one only when a word about output follows.
    # …and only when the sentence HANDS OFF to the output. Round 6's verify: "I will outline
    # my concerns in the next section" and 「我已經讀過這份摘要了」 are content — summary,
    # outline, translate, 摘要, 總結 are ordinary words that can appear in output, which
    # check.py's own rule above says a trigger must never be. What makes "I have summarized
    # the text below" a preamble is the hand-off: below / as follows / a colon / 如下. The
    # declared cost, chosen on purpose, with its ACTUAL boundary: the hand-off must FOLLOW the
    # output word within 40 characters. A preamble with no hand-off ("I have summarized the
    # key points for you."), one whose hand-off LEADS ("Below, I have summarized the meeting."),
    # a bare past tense ("I summarized the text.") and any opener outside the modal list all
    # read as content here — round 7's verify caught 4 of 18 realistic openers. Recall is low by
    # construction and declared at class level in README; false positives are the damaging
    # direction, and the two windows have a fixture on each side of their boundary.
    r"i(?:'ve| have| will| ?'ll| am going to)[^.!?\n]{0,40}"
    r"(?:summari[sz]|rewr(?:ite|ote)|translat|outlin|paraphras)[^.!?\n]{0,40}"
    r"(?::|as follows|below)",
    r"let me (?:summari[sz]e|rewrite|translate|paraphrase|outline)\b",
    r"as requested[,:]",
    r"(?:以下|下面)(?:是|為|为|就是)",
    r"這(?:是|就是)(?:一份|一個|一个)?(?:摘要|翻譯|翻译)",
    r"好的[，,、:：]",
    # `|` binds looser than the character class, so `當然|当然[，,、:：]` meant (當然) OR
    # (当然 + punctuation) — the Traditional form carried no punctuation requirement.
    r"(?:當然|当然)[，,、:：]",
    # 整理 (tidy up) and 回答 (answer) are everyday verbs, and 如下 is not about output —
    # dropping them cost the one true positive 「我已經幫你整理好了。」, which is a preamble
    # while 「我會整理房間，然後出門。」 is not. The difference is 幫你: the model addressing
    # the requester about work done ON THEIR BEHALF. That, not the verb, is the meta signal.
    # The Chinese pattern carries the SAME declared cost as the English one above, and round 7
    # declared only the English: 「我已經整理好這段文字的摘要了。」 and 「我已經翻譯完成了。」
    # — completion reports with no hand-off — read as content now, where before round 7 they
    # were flagged. The trade is the same and made on purpose; it is written here so it is not
    # rediscovered as a regression.
    r"我(?:已經|已经|會|会|來|来|將|将)[^。！？\n]{0,14}"
    r"(?:摘要|總結|总结|翻譯|翻译|改寫|改写)[^。！？\n]{0,10}(?:如下|[:：])",
    # A LABEL IS A LEAD-IN. "Summary: …" and 「摘要：…」 preface the output with its name; the
    # hand-off is the colon, and there is no first person to anchor on.
    r"(?:summary|translation|rewrite|outline|paraphrase)[:：]",
    r"(?:摘要|總結|总结|翻譯|翻译|譯文|译文|改寫|改写)[:：]",
    # …and 幫你 alone is not it either: 「我會幫你確認會議時間」 is an offer to do a task, which
    # is content. Round 4 flagged it. Round 5 narrowed to 幫你…完成 and STILL admitted the
    # future modals 會／將／來, so 「我會在明天幫你完成報告。」 — an offer, one verb over — was
    # flagged again. What the pattern keys on now is the ADVERB 已經, not tense: Chinese has
    # no tense marking, and 「我幫你把報告寫好了」 — a completion report without 已經 — reads
    # as content here. That is the declared cost; round 6's comment said "tense" and was wrong.
    r"我(?:已經|已经)[^。！？\n]{0,8}(?:幫你|幫您|帮你|帮您|為你|为你|替你)"
    r"[^。！？\n]{0,8}(?:好了|完成|做好|弄好|寫好|写好)",
    r"(?:摘要|總結|总结)(?:如下|如下：)",
]
_PREAMBLE_RE = re.compile("|".join(_PREAMBLE_PATTERNS), re.IGNORECASE)

# Markdown emphasis and quoting a model may wrap its opener in.
_LEADING_NOISE = re.compile(r"^[\s>*_`\"'“”‘’\-—•]+")


def check_no_preamble(text, expect):
    head = _LEADING_NOISE.sub("", text)[:120]
    m = _PREAMBLE_RE.match(head)
    return {
        "ok": m is None,
        "observed": head[: m.end()] if m else head[:40],
        "expected": {"opener": "content, not a lead-in"},
        "detail": f"opener matched {m.group(0)!r}" if m else "no known preamble opener",
    }


# ── script_purity ────────────────────────────────────────────────────────────────
# The documented failure on issue #1: a small model asked for 繁體中文 emitted mixed
# Traditional and Simplified.
#
# A CURATED set of characters that exist only in Simplified. It is not exhaustive, and
# that direction is chosen: a false positive would flag a clean reply and quietly
# discredit the harness, whereas a miss only under-reports. This check finds mixing; it
# does not certify purity, and any report should say so.
#
# TWO ROUNDS OF GETTING THIS WRONG, IN OPPOSITE DIRECTIONS. Worth keeping both.
#
# Round 1: the rule was stated here and broken in the data. 紫 (紫色) and 凰 (鳳凰) are the
# SAME codepoint in both scripts, and 划 (划算) and 据 (拮据) are ordinary Traditional
# characters — all four flagged clean Traditional replies, in the one check written for the
# constituency issue #1 calls non-negotiable.
#
# Round 2 "fixed" it by removing every member encodable in Big5, on the theory that Big5
# being Traditional-only made encodability the mechanical form of the rule. It is not.
# Big5 also carries rare ARCHAIC Traditional variants of characters that are, in any modern
# text, plain Simplified markers: 么 (麼), 听 (聽), 圣 (聖), 网 (網), 复 (復/複), 宁 (寧)…
# Twenty members went; only four were the false-positive sources. The other sixteen were
# real detection, and `什么` — about the highest-frequency Simplified-exclusive word there
# is — started passing silently. The property test made that irreversible.
#
# So the sixteen are back, and the guard is a CORPUS rather than a computable property:
# a list of clean Traditional sentences that must all pass, and a list of Simplified
# content that must all be flagged, sampled across every line of this set so deleting one
# fails. Whether a character is Simplified-only is a fact about language, not a property of
# an encoding, and pretending otherwise is what bought the regression.
#
# The residual cost, stated rather than hidden: an archaic or classical Traditional text
# using 宁 (zhù) or 听 (yǐn) is flagged. That is a real false positive and it is accepted —
# eval replies are modern prose, and `什么` outweighs 門屏之間 by orders of magnitude.
_SIMPLIFIED_ONLY = set(
    "这个们会国说时实对发为样点过还进问题关开间长东车见话记认识学写讲议论设计试请谢边远连选达迟爱头买卖员"
    "产业务动办报纸轮转载运输银钱铁钢铜铅锁针线纺织级红绿蓝绍继续经络给结绝统绕维绵编缩缝罗币师帅归当尽层"
    "属岁岗峡巩击凤凭刘则刚创删剑劳势勋匀区医华协单卫厅历厉压厌厨县参双变吗响哑唤啸图园圆块坚坛垒场声壮壳"
    "处备夺奋奖妆妇妈娄学孙宝审宪岛巅帮带帜庆库应庙废弹张录彻径忆态总恋恳恶恼惧惨惯懒战执扩扪扫扬抚护拟拢"
    "拣挚挡挤挥捞损捡换掷掸摄摆摊撵攒败货贝贞负贡财责贤贩贪贫贯贱贴贵贷贸费贺贼贾赁资赋赌赏赐赔赖赚赞赠赢"
    "赵趋跃践跄踪蹑轧轨轩软轰轻较辆辈辉辐辖辗辙辞辽迁违逊递逻遗邓邮邻郑酝释钉钊钓钟钥钦钩钮钳钻铃铝铭铸铺"
    "链销锅锋锐错锡锦键锯镇镜镖门闪闭闯闲闷闻阀阁阅阔队阶阳阴阵陆陈险随隐难雾韦韩顶顷项顺须顽顾顿颁颂预领"
    "颇颈频颖颗题颜额颠风飘飞饥饭饮饰饱饲饼馆驱驰驳驶驻驼驾骂骄验骑骗骤髅鱼鲁鲜鸟鸡鸣鸦鸭鸿鹅鹏鹤鹰麦齐齿"
    "龄龙龟两么听圣坏复宁庄怀惊扑扰网胜赶适吨"
)


def check_script_purity(text, expect):
    want = expect.get("script")
    if want != "traditional":
        raise ValueError("script_purity only implements script='traditional'")
    offenders = sorted({c for c in text if c in _SIMPLIFIED_ONLY})
    return {
        "ok": not offenders,
        "observed": "".join(offenders),
        "expected": {"script": "traditional"},
        "detail": (
            "no Simplified-only characters found (curated set — a miss is possible)"
            if not offenders
            else f"Simplified-only character(s) present: {''.join(offenders)}"
        ),
    }


# ── category_member ──────────────────────────────────────────────────────────────
# For local_classify: the reply must BE one of the offered labels, not a sentence
# mentioning one. "This is a feature request, I think." is a failure to follow the
# format even though the right label is in there.
# Includes the CJK bracket families: a Chinese-language model quoting its label as
# 「feature」 was failing a check that exists to see past exactly that.
_TRAILING_PUNCT = "  \t\r\n\u3000.。!！?？,，、:：;；\"'“”‘’`*_~"
_TRAILING_PUNCT += "「」『』（）()〔〕[]【】《》〈〉{}"


def _norm_label(value):
    """Shared normalization, applied to the reply AND to the candidates/gold."""
    return value.strip().strip(_TRAILING_PUNCT).strip().casefold()


def check_category_member(text, expect):
    categories = expect.get("categories")
    if not isinstance(categories, list) or not categories:
        raise ValueError("category_member needs a non-empty 'categories' list")
    # Normalize BOTH sides. Widening _TRAILING_PUNCT to the bracket families made any
    # candidate that itself ends in one unmatchable: a model copying `feature request (UI)`
    # exactly as the tool's prompt instructs was scored a violation, because the reply lost
    # its trailing `)` and the candidate kept it.
    normalized = _norm_label(text)
    wanted = {_norm_label(str(c)) for c in categories}
    return {
        "ok": normalized in wanted,
        "observed": text.strip()[:80],
        "expected": {"categories": categories},
        "detail": (
            f"{normalized!r} is one of the candidates"
            if normalized in wanted
            else f"{normalized!r} is not one of {sorted(wanted)}"
        ),
    }


# ── non_empty ────────────────────────────────────────────────────────────────────
# The single most obvious delegation failure — the model returned nothing — used to
# score all-green: sentence_count("") is 0 and 0 <= any ceiling, no_preamble finds no
# opener, script_purity finds no offenders. A harness whose stated purpose is to prevent
# "plausible rows, nothing actually asserted" was producing the purest instance of it.
#
# rpc.py runs this on EVERY case regardless of what `expect` says, so a case with an
# empty or missing `expect` can no longer be vacuously green either.
def check_non_empty(text, expect):
    stripped = (text or "").strip()   # str.strip() covers U+3000 and friends
    return {
        "ok": bool(stripped),
        "observed": len(stripped),
        "expected": {"min_chars": 1},
        "detail": "empty or whitespace-only reply" if not stripped
                  else f"{len(stripped)} non-whitespace-bounded character(s)",
    }


# ── label_is ─────────────────────────────────────────────────────────────────────
# Accuracy against a labelled set — issue #1's first ask for local_classify, and the most
# mechanically-checkable expectation in the whole harness: one string comparison.
#
# It was declined for a round on the stated grounds that automating it "needs a labelled
# set this repo does not have", while the case file two lines away said "the answer should
# be `bug`". The labels existed as PROSE in human_review. This moves them into `expect`,
# where a check can see them — `expect` was always the gold-data channel; nothing about the
# text-in/verdict-out contract had to change.
def check_label_is(text, expect):
    gold = expect.get("expected")
    if not isinstance(gold, str) or not gold.strip():
        raise ValueError("label_is needs a non-empty 'expected' string")
    normalized = _norm_label(text)
    want = _norm_label(gold)
    return {
        "ok": normalized == want,
        "observed": text.strip()[:80],
        "expected": {"expected": gold},
        "detail": f"answered {normalized!r}" + ("" if normalized == want else f", gold is {want!r}"),
    }


CHECKS = {
    "non_empty": check_non_empty,
    "label_is": check_label_is,
    "sentence_count": check_sentence_count,
    "no_preamble": check_no_preamble,
    "script_purity": check_script_purity,
    "category_member": check_category_member,
}


def run_one(name, text, expect):
    fn = CHECKS.get(name)
    if fn is None:
        raise KeyError(name)
    result = fn(text, expect)
    result["check"] = name
    return result


def main(argv=None):
    p = Parser(description=__doc__)
    g = p.add_mutually_exclusive_group(required=True)
    g.add_argument("--check", help="run a single named check")
    g.add_argument("--spec", help='JSON object of {check_name: expect_object} — what run.sh calls')
    p.add_argument("--expect", default="{}", help="JSON object of expectations for --check")
    p.add_argument("--text-file", help="read the reply from this file instead of stdin")
    p.add_argument("--list", action="store_true", help=argparse.SUPPRESS)
    args = p.parse_args(argv)

    if args.text_file:
        with open(args.text_file, encoding="utf-8") as fh:
            text = fh.read()
    else:
        text = sys.stdin.read()

    try:
        if args.check:
            expect = json.loads(args.expect)
            print(json.dumps(run_one(args.check, text, expect), ensure_ascii=False))
        else:
            spec = json.loads(args.spec)
            if not isinstance(spec, dict):
                raise ValueError("--spec must be a JSON object")
            results = [run_one(name, text, exp) for name, exp in spec.items()]
            print(
                json.dumps(
                    # NOT `all_ok`. Every document here says an all-green mechanical run
                    # is not a statement that the model was good, and then the only
                    # boolean in the row was called `all_ok` — the literal reading those
                    # documents forbid, and the one any downstream pass-rate would take.
                    # By this repo's own argument (a rule telling an agent not to walk a
                    # path is far weaker than removing the path), the name had to change.
                    {"checks": results, "mechanical_ok": all(r["ok"] for r in results)},
                    ensure_ascii=False,
                )
            )
    except KeyError as e:
        # An unknown check name is a typo in a case file. Failing loudly is the whole
        # point: a silently-skipped check is an eval that reports without checking.
        print(f"unknown check: {e.args[0]} (known: {', '.join(sorted(CHECKS))})", file=sys.stderr)
        return EX_USAGE
    except (ValueError, json.JSONDecodeError) as e:
        print(f"bad expectation: {e}", file=sys.stderr)
        return EX_USAGE
    return 0


if __name__ == "__main__":
    sys.exit(main())
