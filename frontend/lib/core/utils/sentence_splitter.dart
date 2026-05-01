/// Plain-text sentence splitter.
///
/// Splits on `.`, `?`, `!`, `…`, `؟` (Arabic question mark). Tries to keep
/// common abbreviations together (`Mr.`, `e.g.`, `i.e.`, `vs.`, etc.) so a
/// transcript like "Mr. Lee said no." stays as one sentence, not three.
///
/// Returns a list of sentence records with `text` and `startIndex` (offset
/// into the source string) so callers can map UI clicks back to source.
library;

class Sentence {
  const Sentence({required this.text, required this.startIndex});
  final String text;
  final int startIndex;
}

const Set<String> _abbreviations = {
  'mr', 'mrs', 'ms', 'dr', 'prof', 'sr', 'jr',
  'st', 'mt', 'co', 'inc', 'ltd', 'corp', 'vs',
  'e.g', 'i.e', 'etc', 'no', 'cf', 'al', 'a.m', 'p.m',
};

/// Split [text] into sentences. Empty input returns an empty list.
List<Sentence> splitSentences(String text) {
  final trimmed = text.trim();
  if (trimmed.isEmpty) return const [];

  // Match sentence-terminator runs followed by whitespace OR end-of-string.
  // Capture the position just after the run.
  final pattern = RegExp(r'([.!?…؟]+)(\s+|$)');

  final results = <Sentence>[];
  int sentenceStart = 0;
  int searchFrom = 0;

  while (true) {
    final match = pattern.firstMatch(text.substring(searchFrom));
    if (match == null) break;

    final terminatorEnd = searchFrom + match.start + match.group(1)!.length;
    final fullEnd = searchFrom + match.end;

    // Look at the token immediately preceding the terminator. If it's an
    // abbreviation, treat this as not a sentence boundary.
    final precedingSegment = text.substring(sentenceStart, terminatorEnd);
    final lastWord = _lastWordBefore(precedingSegment);
    final isAbbrev = lastWord != null && _abbreviations.contains(lastWord);

    if (!isAbbrev) {
      final raw = text.substring(sentenceStart, terminatorEnd).trim();
      if (raw.isNotEmpty) {
        // Re-anchor startIndex to the first non-whitespace char of the slice.
        final leadingWhitespace = text.substring(sentenceStart, terminatorEnd)
            .indexOf(RegExp(r'\S'));
        final realStart = sentenceStart +
            (leadingWhitespace < 0 ? 0 : leadingWhitespace);
        results.add(Sentence(text: raw, startIndex: realStart));
      }
      sentenceStart = fullEnd;
    }
    searchFrom = fullEnd;
    if (searchFrom >= text.length) break;
  }

  // Trailing text without a terminator.
  if (sentenceStart < text.length) {
    final tail = text.substring(sentenceStart).trim();
    if (tail.isNotEmpty) {
      final leadingWhitespace = text.substring(sentenceStart)
          .indexOf(RegExp(r'\S'));
      final realStart = sentenceStart +
          (leadingWhitespace < 0 ? 0 : leadingWhitespace);
      results.add(Sentence(text: tail, startIndex: realStart));
    }
  }

  return results;
}

String? _lastWordBefore(String segment) {
  // Trim trailing terminators and whitespace, then grab the last alphabetic run.
  final cleaned = segment.replaceAll(RegExp(r'[.!?…؟\s]+$'), '');
  if (cleaned.isEmpty) return null;
  final wordMatch = RegExp(r'([A-Za-z.]+)$').firstMatch(cleaned);
  if (wordMatch == null) return null;
  return wordMatch.group(1)!.toLowerCase();
}
