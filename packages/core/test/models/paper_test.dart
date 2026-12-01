import 'package:sasa_core/sasa_core.dart';
import 'package:test/test.dart';

void main() {
  group('normalizeDoi', () {
    test('strips prefixes, case and trailing punctuation', () {
      expect(
        normalizeDoi('10.1145/3544216.3544249'),
        '10.1145/3544216.3544249',
      );
      expect(normalizeDoi('doi:10.1145/ABC.1'), '10.1145/abc.1');
      expect(normalizeDoi('DOI: 10.1145/abc.1'), '10.1145/abc.1');
      expect(normalizeDoi('https://doi.org/10.1145/abc.1.'), '10.1145/abc.1');
      expect(normalizeDoi('http://dx.doi.org/10.1145/abc.1'), '10.1145/abc.1');
      expect(normalizeDoi(' 10.1000/x%2Fy '), '10.1000/x/y');
    });

    test('rejects what is not a DOI', () {
      expect(normalizeDoi(''), isNull);
      expect(normalizeDoi('10.12/short-registrant'), isNull);
      expect(normalizeDoi('hello'), isNull);
      expect(normalizeDoi('2411.01234'), isNull);
      expect(normalizeDoi('10.1000/50%'), '10.1000/50%');
    });
  });

  group('parseArxivId', () {
    test('accepts the forms seen in feeds, links and Zotero', () {
      expect(parseArxivId('2411.01234'), '2411.01234');
      expect(parseArxivId('2411.01234v3'), '2411.01234');
      expect(parseArxivId('arXiv:2411.01234'), '2411.01234');
      expect(parseArxivId('arXiv: 2411.01234v1'), '2411.01234');
      expect(parseArxivId('https://arxiv.org/abs/2411.01234v2'), '2411.01234');
      expect(
        parseArxivId('https://arxiv.org/pdf/2411.01234.pdf'),
        '2411.01234',
      );
      expect(parseArxivId('oai:arXiv.org:2611.38129v1'), '2611.38129');
      expect(parseArxivId('0704.0001'), '0704.0001');
      expect(parseArxivId('cs/0112017v1'), 'cs/0112017');
      expect(parseArxivId('math.GT/0309136'), 'math.GT/0309136');
    });

    test('reads arXiv DOIs', () {
      expect(parseArxivId('10.48550/arXiv.2411.01234'), '2411.01234');
      expect(
        parseArxivId('https://doi.org/10.48550/arxiv.2411.01234'),
        '2411.01234',
      );
    });

    test('rejects other text', () {
      expect(parseArxivId('10.1145/1234'), isNull);
      expect(parseArxivId('2411'), isNull);
      expect(parseArxivId('https://example.org/abs/2411.01234'), isNull);
    });
  });

  group('paper ids', () {
    test('DOI first, then arXiv, Zotero key and URL', () {
      expect(
        paperIdsFor(
          doi: '10.1145/X',
          arxivId: '2411.01234v2',
          zoteroKey: 'ABCD1234',
          url: 'https://a.org/p',
        ),
        [
          'doi:10.1145/x',
          'arxiv:2411.01234',
          'zotero:ABCD1234',
          'url:https://a.org/p',
        ],
      );
      expect(
        paperIdFor(arxivId: '2411.01234', zoteroKey: 'K'),
        'arxiv:2411.01234',
      );
      expect(paperIdFor(zoteroKey: 'K'), 'zotero:K');
      expect(paperIdFor(), isNull);
    });

    test('an arXiv DOI is the arXiv id, so feed and Zotero copies match', () {
      expect(paperIdFor(doi: '10.48550/arXiv.2411.01234'), 'arxiv:2411.01234');
      expect(
        PaperInfo(title: 'T', doi: '10.48550/arXiv.2411.01234').id,
        PaperInfo(title: 'T', arxivId: 'arXiv:2411.01234v1').id,
      );
    });
  });

  group('PaperInfo', () {
    final full = PaperInfo(
      title: 'Predicting IPv4 services across all ports',
      authors: const ['Liz Izhikevich', 'Renata Teixeira', 'Zakir Durumeric'],
      year: 2022,
      doi: 'https://doi.org/10.1145/3544216.3544249',
      venue: 'SIGCOMM',
      abstract: 'We…',
      zoteroKey: 'ABCD1234',
    );

    test('normalises identifiers', () {
      expect(full.doi, '10.1145/3544216.3544249');
      expect(full.id, 'doi:10.1145/3544216.3544249');
    });

    test('JSON round trip, leaving out what is unknown', () {
      expect(PaperInfo.fromJson(full.toJson()), full);
      expect(PaperInfo(title: 'Only').toJson(), {'title': 'Only'});
    });

    test('byline', () {
      expect(full.byline, 'Izhikevich et al. · 2022 · SIGCOMM');
      expect(
        PaperInfo(title: 'T', authors: const ['A B', 'C D']).byline,
        'B & D',
      );
      expect(PaperInfo(title: 'T', year: 2020).byline, '2020');
      expect(PaperInfo(title: 'T').byline, '');
    });

    test('link prefers the URL, then DOI, then arXiv', () {
      expect(full.link, 'https://doi.org/10.1145/3544216.3544249');
      expect(
        PaperInfo(title: 'T', arxivId: '2411.01234').link,
        'https://arxiv.org/abs/2411.01234',
      );
      expect(PaperInfo(title: 'T', url: 'https://x.org').link, 'https://x.org');
      expect(PaperInfo(title: 'T').link, isNull);
    });
  });

  group('PaperQuery', () {
    test('understands DOIs, arXiv ids and links', () {
      expect(
        PaperQuery.parse(' 10.1145/1234 '),
        const DoiQuery('10.1145/1234'),
      );
      expect(
        PaperQuery.parse('arXiv:2411.01234'),
        const ArxivQuery('2411.01234'),
      );
      expect(
        PaperQuery.parse('https://doi.org/10.48550/arXiv.2411.01234'),
        const ArxivQuery('2411.01234'),
      );
      expect(PaperQuery.parse('attention is all you need'), isNull);
      expect(PaperQuery.parse('  '), isNull);
    });
  });
}
