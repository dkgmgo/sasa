/// Read-only clients for the research sources Sasa uses: Zotero (Web API
/// or the local API of Zotero 7 desktop), RSS/Atom feeds with arXiv's
/// extras, and lookups by arXiv id or DOI. Pure Dart.
library;

export 'src/feeds.dart';
export 'src/http_support.dart'
    show ResearchAuthException, ResearchException, Sleep, researchUserAgent;
export 'src/lookup.dart';
export 'src/tex.dart';
export 'src/zotero.dart';
