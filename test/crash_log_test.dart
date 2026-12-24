import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:social_maker/diagnostics/crash_log.dart';

void main() {
  late Directory dir;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('crashlog');
    CrashLog.initForDirectory(dir, version: '0.0.0+test');
  });

  tearDown(() => dir.deleteSync(recursive: true));

  test('records errors, notes and the session header', () async {
    CrashLog.note('export started');
    CrashLog.record(
      StateError('boom'),
      StackTrace.current,
      context: 'merge',
    );
    await CrashLog.flush();
    final text = CrashLog.file!.readAsStringSync();
    expect(text, contains('== session'));
    expect(text, contains('v0.0.0+test'));
    expect(text, contains('export started'));
    expect(text, contains('ERROR [merge] Bad state: boom'));
    expect(text, contains('crash_log_test.dart'));
  });

  test('truncates very long stacks', () async {
    final stack = StackTrace.fromString(
      List.generate(60, (i) => '#$i frame$i').join('\n'),
    );
    CrashLog.record(Exception('x'), stack);
    await CrashLog.flush();
    final text = CrashLog.file!.readAsStringSync();
    expect(text, contains('#39 frame39'));
    expect(text, isNot(contains('#40 frame40')));
    expect(text, contains('... (20 more)'));
  });

  test('rotates past the size cap and keeps one backup', () async {
    CrashLog.file!.writeAsStringSync('x' * (513 * 1024));
    CrashLog.note('after rotation');
    await CrashLog.flush();
    expect(File('${CrashLog.file!.path}.1').existsSync(), isTrue);
    final text = CrashLog.file!.readAsStringSync();
    expect(text.length, lessThan(4096));
    expect(text, contains('== rotated'));
    expect(text, contains('after rotation'));
  });

  test('collapses consecutive repeated messages', () async {
    for (var i = 0; i < 5; i++) {
      CrashLog.note('same failure');
    }
    CrashLog.note('something else');
    await CrashLog.flush();
    final text = CrashLog.file!.readAsStringSync();
    expect('same failure'.allMatches(text).length, 1);
    expect(text, contains('last message repeated 4 more times'));
    expect(text, contains('something else'));
  });

  test('clips very long messages', () async {
    CrashLog.note('m${'x' * 3000}');
    await CrashLog.flush();
    final text = CrashLog.file!.readAsStringSync();
    expect(text, contains('... (+1001 chars)'));
    expect(text.length, lessThan(3000));
  });

  test('buffers entries logged before the file opens', () async {
    CrashLog.resetForTesting();
    CrashLog.note('early bird');
    CrashLog.initForDirectory(dir, version: '0.0.0+test');
    await CrashLog.flush();
    final text = CrashLog.file!.readAsStringSync();
    expect(text, contains('early bird'));
    // The session header still comes first.
    expect(text.indexOf('== session'), lessThan(text.indexOf('early bird')));
  });

  test('a recorded error is offered as a crash on the next launch', () async {
    expect(CrashLog.crashedLastSession, isFalse);
    CrashLog.record(StateError('boom'), StackTrace.current);
    await CrashLog.flush();
    expect(File('${dir.path}/crash-pending').existsSync(), isTrue);

    // Next launch: the marker reads as a crash, once.
    CrashLog.resetForTesting();
    CrashLog.initForDirectory(dir, version: '0.0.0+test');
    expect(CrashLog.crashedLastSession, isTrue);
    expect(File('${dir.path}/crash-pending').existsSync(), isFalse);

    // And a clean session leaves nothing behind.
    CrashLog.resetForTesting();
    CrashLog.initForDirectory(dir, version: '0.0.0+test');
    expect(CrashLog.crashedLastSession, isFalse);
  });

  test('an error before the file opens still leaves the marker', () async {
    CrashLog.resetForTesting();
    CrashLog.record(StateError('early boom'), StackTrace.current);
    CrashLog.initForDirectory(dir, version: '0.0.0+test');
    await CrashLog.flush();
    expect(File('${dir.path}/crash-pending').existsSync(), isTrue);
  });

  test('a recorded error reaches the remote reporter, notes do not', () {
    final reported = <Object>[];
    CrashLog.reporter = (error, stack) => reported.add(error);
    CrashLog.note('breadcrumb');
    final boom = StateError('boom');
    CrashLog.record(boom, StackTrace.current);
    expect(reported, [boom]);
  });

  test('a throwing reporter never breaks record', () {
    CrashLog.reporter = (error, stack) => throw StateError('reporter down');
    CrashLog.record(StateError('boom'), StackTrace.current);
  });

  test('never throws when the directory disappears', () async {
    dir.deleteSync(recursive: true);
    CrashLog.note('ghost');
    await CrashLog.flush();
    dir.createSync(); // for tearDown
  });
}
