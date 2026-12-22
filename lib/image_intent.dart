/// Recognises plain requests for a new picture ("draw a fox", "generate an
/// image of a castle", "make me a logo for ...") so they go to an image model
/// automatically. Questions about images ("what is in this image?") and
/// requests for text about pictures stay with the chat model.
bool wantsImage(String text) {
  final t = text.trim().toLowerCase();
  if (t.isEmpty || t.length > 2000) return false;
  // Questions and analysis of an existing picture are chat requests.
  if (RegExp(
    r'^(what|why|how|who|where|when|which|is|are|does|do|can you (describe|explain|tell|read))\b',
  ).hasMatch(t)) {
    return false;
  }
  if (RegExp(
    r'\b(describe|caption|analy[sz]e|explain|summari[sz]e|transcribe|prompt for|alt text)\b',
  ).hasMatch(t)) {
    return false;
  }
  const noun =
      r'(image|picture|pic|photo|illustration|drawing|painting|sketch|logo|icon|sticker|wallpaper|poster|portrait|render|artwork|cartoon|comic|meme|avatar)s?';
  final verb =
      r'^(please\s+)?(can you\s+|could you\s+)?(generate|create|make|draw|paint|sketch|design|render|illustrate|produce|imagine)\b';
  if (RegExp(
    r'^(please\s+)?(can you\s+|could you\s+)?(draw|paint|sketch|illustrate)\b',
  ).hasMatch(t)) {
    return true;
  }
  return RegExp(verb).hasMatch(t) &&
      // The picture word must head the object: "a logo for", not "a
      // picture book".
      RegExp(
        '$verb\\s+([a-z0-9-]+\\s+){0,5}$noun(\\s+(of|for|with|that|showing|in|on|where|about|like)\\b|\\s*[,.!]|\\s*\$)',
      ).hasMatch(t);
}
