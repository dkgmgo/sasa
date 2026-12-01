import 'package:http/http.dart' as http;
import 'package:sasa_core/sasa_core.dart';
import 'package:sasa_research/sasa_research.dart';
import 'package:test/test.dart';

import 'helpers.dart';

void main() {
  final clock = FakeClock(DateTime.utc(2026, 12, 1));

  group('arXiv', () {
    test('parses the API entry', () {
      final p = paperFromArxivApi(fixture('arxiv_api.xml'))!;
      expect(p.title, 'Attention Is All You Need');
      expect(p.arxivId, '1706.03762');
      expect(p.authors, ['Ashish Vaswani', 'Noam Shazeer']);
      expect(p.year, 2017);
      expect(p.url, 'https://arxiv.org/abs/1706.03762');
      expect(p.venue, 'arXiv');
      expect(p.abstract, startsWith('The dominant'));
      expect(p.id, 'arxiv:1706.03762');
    });

    test('no entry: unknown id', () {
      expect(paperFromArxivApi(fixture('arxiv_api_empty.xml')), isNull);
      expect(() => paperFromArxivApi('nope'), throwsFormatException);
    });

    test('lookup asks the API by id', () async {
      final fake = FakeHttp((_) => xml(fixture('arxiv_api.xml')));
      final p = await PaperLookup(
        client: fake.client,
        clock: clock,
      ).lookup(const ArxivQuery('1706.03762'));
      expect(p!.title, 'Attention Is All You Need');
      expect(
        fake.seen.single.uri.toString(),
        'https://export.arxiv.org/api/query?id_list=1706.03762',
      );
    });
  });

  group('DOI', () {
    test('parses CSL JSON', () async {
      final fake = FakeHttp((_) => json(fixture('csl.json')));
      final p = await PaperLookup(
        client: fake.client,
        clock: clock,
      ).lookup(const DoiQuery('10.1145/3544216.3544249'));
      expect(p!.title, 'Predicting IPv4 services across all ports');
      expect(p.authors, [
        'Liz Izhikevich',
        'Renata Teixeira',
        'The Example Consortium',
      ]);
      expect(p.year, 2022);
      expect(p.venue, 'Proceedings of the ACM SIGCOMM 2022 Conference');
      expect(p.abstract, 'We predict services.');
      expect(p.url, 'https://doi.org/10.1145/3544216.3544249');
      final seen = fake.seen.single;
      expect(seen.uri.toString(), 'https://doi.org/10.1145/3544216.3544249');
      expect(seen.headers['Accept'], 'application/vnd.citationstyles.csl+json');
    });

    test('an arXiv DOI record is the arXiv paper', () {
      final p = paperFromCsl({
        'DOI': '10.48550/arXiv.1706.03762',
        'title': 'Attention',
        'publisher': 'arXiv',
        'issued': {
          'date-parts': [
            [2017],
          ],
        },
      })!;
      expect(p.id, 'arxiv:1706.03762');
      expect(p.venue, 'arXiv');
    });

    test('unknown DOI gives null; other errors throw', () async {
      final missing = PaperLookup(
        client: FakeHttp((_) => http.Response('', 404)).client,
        clock: clock,
      );
      expect(await missing.doi('10.1145/none'), isNull);
      final broken = PaperLookup(
        client: FakeHttp((_) => http.Response('', 500)).client,
        clock: clock,
      );
      await expectLater(
        broken.doi('10.1145/x'),
        throwsA(isA<ResearchException>()),
      );
    });
  });

  test('TeX accents', () {
    expect(decodeTex(r'Yi\u{g}it \.Ince'), 'Yiğit İnce');
    expect(decodeTex("Ren{\\'e}e M\\\"uller"), 'Renée Müller');
    expect(decodeTex(r'Fran\c{c}ois \v{S}ime'), 'François Šime');
    expect(decodeTex(r'S{\o}ren Gro\ss e \l{}ukasz'), 'Søren Große łukasz');
    expect(decodeTex('Plain Name'), 'Plain Name');
  });
}
