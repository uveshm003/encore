/// A whole Encore to put on screen: real storage, the real engine and real WAV
/// files, with stand-ins for the audio device, the microphone and the plugins.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:encore/app/app.dart';
import 'package:encore/app/app_services.dart';
import 'package:encore/core/audio_buffer.dart';
import 'package:encore/engine/audio_output.dart';
import 'package:encore/engine/engine_config.dart';
import 'package:encore/engine/playback_engine.dart';
import 'package:encore/io/audio_file_format.dart';
import 'package:encore/io/codec/codec_registry.dart';
import 'package:encore/io/codec/transcoder.dart';
import 'package:encore/io/codec/wav_codec.dart';
import 'package:encore/io/codec/wav_transcoder.dart';
import 'package:encore/library/media_item.dart';
import 'package:encore/project/models/audio_asset.dart';
import 'package:encore/project/models/clip.dart' as model;
import 'package:encore/project/models/project.dart';
import 'package:encore/project/models/take.dart';
import 'package:encore/project/models/track.dart';
import 'package:encore/project/models/transport_settings.dart';
import 'package:encore/separation/inference_backend.dart';
import 'package:encore/storage/app_paths.dart';
import 'package:encore/ui/theme.dart';
import 'package:file_picker_platform_interface/file_picker_platform_interface.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../engine/fakes.dart';
import 'ui_harness.dart';

/// How much is in the library.
enum Shelf { empty, typical, awkward }

class EncoreWorld {
  EncoreWorld._(this.root, this.services, this.output, this.input);

  final Directory root;
  final AppServices services;
  final NullAudioOutput output;
  final FakeAudioInput input;
  final files = FakeFilePicker();

  /// Project ids by what is interesting about them.
  final Map<String, String> projects = {};

  static const _record = MethodChannel('com.llfbandit.record/messages');
  static const _media = MethodChannel('com.encore/media');

  /// Bytes the platform says are free, or null for "will not say".
  int? freeSpace;

  static Future<EncoreWorld> open({
    Shelf shelf = Shelf.typical,
    bool onboarded = true,
  }) async {
    await loadRealFonts();
    await _makeTone();
    final root = Directory.systemTemp.createTempSync('encore-ui');
    final paths = AppPaths(root);
    await paths.ensureDirectories();
    final items = switch (shelf) {
      Shelf.empty => const <(String, AudioFileFormat, int)>[],
      Shelf.typical => const [
        ('Midnight City', AudioFileFormat.mp3, 232),
        ('Dreams', AudioFileFormat.flac, 254),
      ],
      Shelf.awkward => _awkwardSongs,
    };
    _writeLibrary(paths, items);
    if (onboarded) {
      File(
        '${root.path}/settings.json',
      ).writeAsStringSync('{"hasSeenOnboarding": true}');
    }

    final output = NullAudioOutput();
    final input = FakeAudioInput();
    late final EncoreWorld world;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      ..setMockMethodCallHandler(_record, (call) async {
        if (call.method == 'listInputDevices') {
          return [
            {'id': 'mic', 'label': 'Built-in Microphone'},
            {
              'id': 'usb',
              'label': 'Scarlett 18i20 USB Audio Interface (3rd generation)',
            },
          ];
        }
        return null;
      })
      ..setMockMethodCallHandler(_media, (call) async {
        if (call.method == 'freeSpace') return world.freeSpace;
        return null;
      });

    final services = await AppServices.create(
      paths: paths,
      engine: PlaybackEngine(
        config: const EngineConfig(blockFrames: 512, bufferedBlocks: 2),
        output: output,
        input: input,
      ),
      codecs: CodecRegistry([const _PhoneTranscoder(), const WavTranscoder()]),
      inference: const UnavailableInferenceBackend(),
    );
    world = EncoreWorld._(root, services, output, input);
    FilePickerPlatform.instance = world.files;
    switch (shelf) {
      case Shelf.empty:
        break;
      case Shelf.typical:
        await world._addProject('typical', name: 'Midnight City');
        await world._addProject('second', name: 'Dreams, slower');
      case Shelf.awkward:
        await world._seedAwkwardProjects();
    }
    return world;
  }

  Future<void> close() async {
    await services.dispose();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      ..setMockMethodCallHandler(_record, null)
      ..setMockMethodCallHandler(_media, null);
    if (root.existsSync()) root.deleteSync(recursive: true);
  }

  /// One screen inside the app's own theme and services.
  Widget wrap(Widget screen) => ServicesScope(
    services: services,
    child: MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: EncoreTheme.dark(),
      home: screen,
    ),
  );

  Widget app() => EncoreApp(services: services);

  /// Lets the audio device and the microphone run for a moment.
  Future<void> runAudio([int blocks = 4]) async {
    output.pump(blocks);
    if (input.isCapturing) {
      for (var i = 0; i < blocks; i++) {
        await input.emit(FakeAudioInput.block(0.4));
      }
    }
  }

  // ------------------------------------------------------------------ content

  static const _awkwardSongs = [
    (
      'The Whole Second Movement Played Straight Through Without Stopping, '
          'Take Four (Remastered 2024 Deluxe Edition) [Official Audio]',
      AudioFileFormat.ogg,
      3 * 60 * 60 + 61,
    ),
    (
      'Donaudampfschifffahrtselektrizitaetenhauptbetriebswerkbauunterbeamten',
      AudioFileFormat.wav,
      1,
    ),
    ('👨‍👩‍👧‍👦🎸 first song!! 🎉', AudioFileFormat.m4a, 100),
    ('أغنية طويلة جدا عن الرحلة إلى الجبل', AudioFileFormat.matroska, 100),
    (' ', AudioFileFormat.unknown, 0),
    ('Song 6', AudioFileFormat.mp3, 200),
    ('Song 7', AudioFileFormat.mp3, 200),
    ('Song 8', AudioFileFormat.mp3, 200),
    ('Song 9', AudioFileFormat.mp3, 200),
    ('Song 10', AudioFileFormat.mp3, 200),
  ];

  static void _writeLibrary(
    AppPaths paths,
    List<(String, AudioFileFormat, int)> songs,
  ) {
    if (songs.isEmpty) return;
    final now = DateTime.now();
    final items = <MediaItem>[];
    for (final (index, (title, format, seconds)) in songs.indexed) {
      final id = 'song$index';
      final file = File('${paths.libraryItem(id).path}/audio.wav');
      file.parent.createSync(recursive: true);
      file.writeAsBytesSync(_tone);
      items.add(
        MediaItem(
          id: id,
          title: title,
          sourcePath: '/music/$title',
          sourceKey: 'key$index',
          sourceFormat: format,
          sourceSampleRate: index.isEven ? 44100 : 48000,
          sourceChannelCount: 2,
          sampleRate: 48000,
          channelCount: 2,
          frameCount: seconds * 48000,
          importedAt: now.subtract(Duration(days: index)),
        ),
      );
    }
    paths.libraryIndex.writeAsStringSync(
      jsonEncode({
        'items': [for (final item in items) item.toJson()],
      }),
    );
  }

  /// Two seconds of a sine, as a file.
  static late Uint8List _tone;
  static bool _toneMade = false;

  static Future<void> _makeTone() async {
    if (_toneMade) return;
    _toneMade = true;
    final audio = AudioBuffer.silence(
      channelCount: 2,
      frameCount: 96000,
      sampleRate: 48000,
    );
    for (var i = 0; i < 96000; i++) {
      final value = 0.4 * math.sin(i / 20) * math.sin(i / 9000);
      audio.channels[0][i] = value;
      audio.channels[1][i] = value;
    }
    final folder = Directory.systemTemp.createTempSync('encore-tone');
    final path = '${folder.path}/tone.wav';
    await WavCodec.write(path, audio);
    _tone = File(path).readAsBytesSync();
    folder.deleteSync(recursive: true);
  }

  Future<Project> _addProject(
    String key, {
    required String name,
    List<Track> Function(String asset)? tracks,
    bool withFile = true,
    TransportSettings? transport,
  }) async {
    final repository = services.projects;
    var project = await repository.create(name: name, sourceTitle: name);
    final path = repository.assetPathFor(project.id, 'a');
    if (withFile) {
      File(path)
        ..parent.createSync(recursive: true)
        ..writeAsBytesSync(_tone);
    }
    project = project.copyWith(
      assets: [
        AudioAsset(
          id: 'a',
          path: path,
          origin: AssetOrigin.separated,
          sampleRate: 48000,
          channelCount: 2,
          frameCount: 96000,
        ),
      ],
      tracks:
          tracks?.call('a') ??
          [
            Track(
              id: 't1',
              name: 'Instrumental',
              kind: TrackKind.instrumental,
              clips: [clip('c1')],
            ),
            Track(
              id: 't2',
              name: 'Vocals',
              kind: TrackKind.vocals,
              muted: true,
              clips: [clip('c2')],
            ),
            const Track(
              id: 't3',
              name: 'My vocal',
              kind: TrackKind.recording,
              recordArmed: true,
            ),
          ],
      transport: transport,
    );
    project = await repository.save(project);
    projects[key] = project.id;
    return project;
  }

  static model.Clip clip(
    String id, {
    int start = 0,
    int length = 96000,
    int fade = 0,
  }) => model.Clip(
    id: id,
    assetId: 'a',
    timelineStart: start,
    assetOffset: 0,
    length: length,
    fadeInFrames: fade,
    fadeOutFrames: fade,
  );

  Future<void> _seedAwkwardProjects() async {
    final when = DateTime(2026, 12, 31, 9, 5);
    await _addProject(
      'busy',
      name:
          'The Whole Second Movement Played Straight Through, Take Four '
          '(Remastered 2024 Deluxe Edition) copy copy copy',
      transport: const TransportSettings(
        loopEnabled: true,
        loopStart: 20000,
        loopEnd: 60000,
        metronomeEnabled: true,
      ),
      tracks: (asset) => [
        for (final (index, kind) in TrackKind.values.indexed)
          Track(
            id: 'k$index',
            name: 'A track with quite a long name, number $index',
            kind: kind,
            gain: index == 0 ? 0 : 1.9,
            pan: index.isEven ? -1 : 0.73,
            soloed: index == 2,
            recordArmed: kind == TrackKind.recording,
            takes: [
              for (var take = 0; take < 12; take++)
                Take(
                  id: 'k$index-$take',
                  assetId: asset,
                  name: 'Take ${take + 1}',
                  recordedAt: when,
                  timelineStart: 0,
                  length: 96000,
                ),
            ],
            activeTakeId: 'k$index-3',
            clips: [
              clip('b$index', fade: 9000),
              clip('d$index', start: 120000, length: 3),
              clip('e$index', start: 48000 * 60 * 90),
            ],
          ),
      ],
    );
    await _addProject('missing', name: 'Lost its audio', withFile: false);
    await _addProject('bare', name: 'Nothing in it', tracks: (_) => const []);
    for (var i = 0; i < 6; i++) {
      await _addProject('p$i', name: 'Project $i');
    }
  }
}

/// What an Android phone reports: everything but WMA, and AAC to write.
class _PhoneTranscoder implements Transcoder {
  const _PhoneTranscoder();

  @override
  String get name => 'MediaCodec';

  @override
  int get priority => 100;

  @override
  Future<bool> isAvailable() async => true;

  @override
  Future<Set<AudioFileFormat>> decodableFormats() async => {
    AudioFileFormat.mp3,
    AudioFileFormat.aac,
    AudioFileFormat.m4a,
    AudioFileFormat.flac,
    AudioFileFormat.ogg,
    AudioFileFormat.opus,
    AudioFileFormat.amr,
    AudioFileFormat.matroska,
    AudioFileFormat.threeGp,
  };

  @override
  Future<Set<AudioFileFormat>> encodableFormats() async => {
    AudioFileFormat.m4a,
  };

  Future<T> _refuse<T>() =>
      const WavTranscoder().probe('/nowhere.wav').then((_) => throw 'refused');

  @override
  Future<AudioFileInfo> probe(String path) => _refuse();

  @override
  Future<AudioFileInfo> decodeToWav({
    required String source,
    required String destination,
    int? sampleRate,
    int? channelCount,
  }) => _refuse();

  @override
  Future<void> encodeFromWav({
    required String source,
    required String destination,
    required AudioFileFormat format,
    required int bitRate,
    int? sampleRate,
  }) => _refuse();
}

class FakeFilePicker extends FilePickerPlatform {
  Object? failure;
  List<String> picks = const [];
  String? folder;

  @override
  Future<List<PlatformFile>> pickFiles({
    String? dialogTitle,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Function(FilePickerStatus)? onFileLoading,
    int compressionQuality = 0,
    AndroidOptions androidOptions = const AndroidOptions(),
    DarwinOptions darwinOptions = const DarwinOptions(),
    WindowsOptions windowsOptions = const WindowsOptions(),
    LinuxOptions linuxOptions = const LinuxOptions(),
    WebOptions webOptions = const WebOptions(),
  }) async {
    if (failure != null) throw failure!;
    return [for (final path in picks) _Picked(path)];
  }

  @override
  Future<String?> getDirectoryPath({
    String? dialogTitle,
    String? initialDirectory,
    AndroidOptions androidOptions = const AndroidOptions(),
    DarwinOptions darwinOptions = const DarwinOptions(),
    WindowsOptions windowsOptions = const WindowsOptions(),
    LinuxOptions linuxOptions = const LinuxOptions(),
    WebOptions webOptions = const WebOptions(),
  }) async {
    if (failure != null) throw failure!;
    return folder;
  }
}

base class _Picked extends PlatformFile {
  _Picked(this._path);

  final String _path;

  @override
  String get name => uri.pathSegments.last;

  @override
  Uri get uri => Uri.file(_path);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
