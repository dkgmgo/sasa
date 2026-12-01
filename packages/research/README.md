# sasa_research

Pure-Dart clients for the research sources Sasa reads (read-only):

- Zotero: the Web API v3 (`api.zotero.org`, with an API key) or the local API of Zotero 7 desktop
  (`localhost:23119`, Linux), filtered by tag or collection.
- RSS 2.0 / Atom feeds, with arXiv's extras (`rss.arxiv.org/rss/<category>`).
- Lookups by arXiv id (`export.arxiv.org` API) and DOI (`doi.org` CSL JSON).

Every client takes an `http.Client`, so tests run against recorded responses.
