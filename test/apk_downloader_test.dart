import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:path/path.dart' as p;
import 'package:mornye/services/apk_downloader.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('com.zarz.mornye/backend');
  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  for (final knownLength in [true, false]) {
    test(
      'APK progress is bounded for chunk bursts and finishes with the latest byte count ($knownLength)',
      () async {
        final directory = await Directory.systemTemp.createTemp(
          'mornye-progress-test-',
        );
        addTearDown(() => directory.delete(recursive: true));
        final chunks = [
          [0x50, 0x4b, 0x03, 0x04],
          for (var i = 1; i < 1000; i++) List<int>.filled(64, i % 256),
        ];
        final total = chunks.fold<int>(0, (sum, chunk) => sum + chunk.length);
        final client = MockClient.streaming(
          (request, body) async => http.StreamedResponse(
            Stream<List<int>>.fromIterable(chunks),
            200,
            contentLength: knownLength ? total : null,
          ),
        );
        addTearDown(client.close);
        final progress = <(int, int)>[];
        final clock = Stopwatch()..start();
        final path = await ApkDownloader.downloadApk(
          url: 'https://updates.example.test/update.apk',
          version: 'burst',
          client: client,
          downloadDirectory: directory,
          onProgress: (received, length) => progress.add((received, length)),
        );
        expect(path, isNotNull);
        expect(progress.first, (0, knownLength ? total : 0));
        expect(progress.last, (total, knownLength ? total : 0));
        expect(
          progress.length,
          lessThanOrEqualTo(2 + clock.elapsedMilliseconds ~/ 500),
        );
        expect(await File(path!).length(), total);
        final count = progress.length;
        await Future<void>.delayed(Duration.zero);
        expect(progress.length, count);
      },
    );
  }

  test(
    'APK progress still updates while a slower stream is downloading',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'mornye-progress-test-',
      );
      addTearDown(() => directory.delete(recursive: true));
      Stream<List<int>> chunks() async* {
        yield [0x50, 0x4b, 0x03, 0x04];
        await Future<void>.delayed(const Duration(milliseconds: 550));
        yield [1, 2, 3];
        yield [4, 5, 6];
      }

      final client = MockClient.streaming(
        (request, body) async =>
            http.StreamedResponse(chunks(), 200, contentLength: 10),
      );
      addTearDown(client.close);
      final progress = <int>[];
      final path = await ApkDownloader.downloadApk(
        url: 'https://updates.example.test/update.apk',
        version: 'slow',
        client: client,
        downloadDirectory: directory,
        onProgress: (received, _) => progress.add(received),
      );
      expect(path, isNotNull);
      expect(progress, [0, 7, 10]);
    },
  );

  test('APK updater resumes a matching partial and verifies SHA-256', () async {
    final directory = await Directory.systemTemp.createTemp(
      'mornye-updater-test-',
    );
    addTearDown(() async {
      if (await directory.exists()) await directory.delete(recursive: true);
    });
    final payload = <int>[
      0x50,
      0x4b,
      0x03,
      0x04,
      ...List.generate(64, (i) => i),
    ];
    const version = '5.0.0';
    const url = 'https://updates.example.test/Froggy.apk';
    final finalPath = p.join(directory.path, 'Froggy-$version.apk');
    final part = File('$finalPath.part');
    await part.writeAsBytes(payload.sublist(0, 12));
    await File(
      '$finalPath.part.json',
    ).writeAsString(jsonEncode({'url': url, 'etag': '"release-1"'}));

    final client = MockClient((request) async {
      expect(request.headers['range'], 'bytes=12-');
      expect(request.headers['if-range'], '"release-1"');
      return http.Response.bytes(
        payload.sublist(12),
        206,
        headers: {
          'content-range': 'bytes 12-${payload.length - 1}/${payload.length}',
          'content-length': '${payload.length - 12}',
          'etag': '"release-1"',
        },
        request: request,
      );
    });
    var lastReceived = 0;
    var lastTotal = 0;

    final downloaded = await ApkDownloader.downloadApk(
      url: url,
      version: version,
      expectedSha256: sha256.convert(payload).toString(),
      client: client,
      downloadDirectory: directory,
      onProgress: (received, total) {
        lastReceived = received;
        lastTotal = total;
      },
    );

    expect(downloaded, finalPath);
    expect(await File(finalPath).readAsBytes(), payload);
    expect(lastReceived, payload.length);
    expect(lastTotal, payload.length);
    expect(await part.exists(), isFalse);
    expect(await File('$finalPath.part.json').exists(), isFalse);
  });

  test(
    'native hashing verifies the completed partial before publishing',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'mornye-native-updater-test-',
      );
      addTearDown(() => directory.delete(recursive: true));
      final payload = <int>[0x50, 0x4b, 0x03, 0x04, 1, 2, 3];
      final expected = sha256.convert(payload).toString();
      var hashes = 0;
      var nativeDigest = expected;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            expect(call.method, 'runNativeDataJob');
            final args = Map<String, dynamic>.from(call.arguments as Map);
            final request = jsonDecode(args['request_json'] as String) as Map;
            expect(request['operation'], 'hash_file');
            final file = File(request['path'] as String);
            expect(file.path, endsWith('.apk.part'));
            expect(await file.readAsBytes(), payload);
            hashes++;
            return {'sha256': nativeDigest};
          });
      final client = MockClient(
        (request) async => http.Response.bytes(payload, 200, request: request),
      );
      final downloaded = await ApkDownloader.downloadApk(
        url: 'https://updates.example.test/update.apk',
        version: 'native',
        expectedSha256: expected,
        client: client,
        downloadDirectory: directory,
      );
      expect(downloaded, isNotNull);
      expect(await File(downloaded!).readAsBytes(), payload);
      nativeDigest = '0' * 64;
      final rejected = await ApkDownloader.downloadApk(
        url: 'https://updates.example.test/update.apk',
        version: 'mismatch',
        expectedSha256: expected,
        client: client,
        downloadDirectory: directory,
      );
      expect(rejected, isNull);
      expect(hashes, 2);
      expect(
        await File('${directory.path}/Froggy-mismatch.apk').exists(),
        false,
      );
      expect(
        await File('${directory.path}/Froggy-mismatch.apk.part').exists(),
        false,
      );
    },
  );

  test('retrying install reuses only a matching verified file', () async {
    final dir = await Directory.systemTemp.createTemp('froggy-retry-');
    addTearDown(() => dir.delete(recursive: true));
    final payload = [0x50, 0x4b, 3, 4, 1, 2, 3];
    final expected = sha256.convert(payload).toString();
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      final args = call.arguments as Map;
      final request = jsonDecode(args['request_json'] as String) as Map;
      final bytes = await File(request['path'] as String).readAsBytes();
      return {'sha256': sha256.convert(bytes).toString()};
    });
    var requests = 0;
    final client = MockClient((request) async {
      requests++;
      return http.Response.bytes(payload, 200, request: request);
    });
    addTearDown(client.close);
    Future<String?> download() => ApkDownloader.downloadApk(
      url: 'https://updates.example.test/Froggy.apk',
      version: '5.5.10',
      expectedSha256: expected,
      client: client,
      downloadDirectory: dir,
    );
    final first = await download();
    expect(first, isNotNull);
    expect(await download(), first);
    expect(requests, 1);
    await File(first!).writeAsBytes([0]);
    expect(await download(), first);
    expect(requests, 2);
  });

  test('a corrupted partial retries once from zero before installation', () async {
    final dir = await Directory.systemTemp.createTemp('froggy-corrupt-');
    addTearDown(() => dir.delete(recursive: true));
    const url = 'https://updates.example.test/Froggy.apk';
    final part = File(p.join(dir.path, 'Froggy-5.6.0.apk.part'));
    final payload=[0x50,0x4b,3,4,1,2,3,4];
    await part.writeAsBytes([0x50,0x4b,3,4,8]);
    await File('${part.path}.json').writeAsString(jsonEncode({'url':url}));
    var requests = 0;
    final client = MockClient((request) async {
      if (++requests==1) {
        expect(request.headers['range'], 'bytes=5-');
        return http.Response.bytes(payload.sublist(5),206,headers:{'content-range':'bytes 5-7/8'});
      }
      expect(request.headers['range'], isNull);
      return http.Response.bytes(payload,200);
    });
    addTearDown(client.close);
    final result=await ApkDownloader.downloadApk(url:url,version:'5.6.0',client:client,
      downloadDirectory:dir,expectedSha256:sha256.convert(payload).toString());
    expect(requests,2);
    expect(await File(result!).readAsBytes(),payload);
    expect(await part.exists(),isFalse);
  });

  test('a rejected range starts a new clean download', () async {
    final dir = await Directory.systemTemp.createTemp('froggy-part-');
    addTearDown(() => dir.delete(recursive: true));
    const url = 'https://updates.example.test/Froggy.apk';
    final part = File(p.join(dir.path, 'Froggy-5.5.10.apk.part'));
    await part.writeAsBytes([1, 2]);
    await File('${part.path}.json').writeAsString(jsonEncode({'url': url}));
    var requests = 0;
    final client = MockClient((request) async {
      requests++;
      if (requests == 1) {
        expect(request.headers['range'], 'bytes=2-');
        return http.Response('', 416);
      }
      expect(request.headers['range'], isNull);
      return http.Response.bytes([0x50, 0x4b, 3, 4], 200);
    });
    addTearDown(client.close);
    final path = await ApkDownloader.downloadApk(
      url: url,
      version: '5.5.10',
      client: client,
      downloadDirectory: dir,
    );
    expect(path, isNotNull);
    expect(requests, 2);
    expect(await part.exists(), isFalse);
  });

  test(
    'the installer reports signature and permission errors to the dialog',
    () async {
      const updates = MethodChannel('com.amangamer.froggy/updates');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      addTearDown(() => messenger.setMockMethodCallHandler(updates, null));
      for (final status in ApkInstallResult.values) {
        messenger.setMockMethodCallHandler(updates, (call) async {
          expect(call.method, 'install');
          expect(call.arguments, {'path': '/Froggy.apk', 'version': '5.5.10'});
          return status.name;
        });
        expect(
          await ApkDownloader.installApk('/Froggy.apk', version: '5.5.10'),
          status,
        );
      }
    },
  );
}
