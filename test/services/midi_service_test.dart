import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_midi_command/flutter_midi_command.dart';
// ignore: depend_on_referenced_packages
import 'package:flutter_midi_command_platform_interface/flutter_midi_command_platform_interface.dart'
    show MidiCommandPlatform;
import 'package:flutter_test/flutter_test.dart';
import 'package:stavelight/app/app_state.dart';
import 'package:stavelight/services/midi_service.dart';

void main() {
  late _FakeMidiPlatform platform;
  late _FakeBleTransport ble;
  late MidiService service;

  setUp(() {
    MidiCommand.resetForTest();
    platform = _FakeMidiPlatform();
    MidiCommand.setPlatformOverride(platform);
    ble = _FakeBleTransport();
    service = MidiService(
      bluetoothScanWindow: Duration.zero,
      bleTransportFactory: () => ble,
    );
  });

  tearDown(() {
    service.dispose();
    platform.close();
    MidiCommand.resetForTest();
  });

  test('receives notes from a BLE keyboard after Bluetooth setup', () async {
    await service.refresh();
    await service.scanBluetooth();

    expect(service.devices.map((device) => device.id), contains(ble.device.id));
    await service.connect(ble.device);

    ble.emitNoteOn(60, 100);
    await Future<void>.delayed(Duration.zero);

    expect(service.lastRawNote, 60);
    expect(service.held, contains(60));
  });

  testWidgets('AppState keeps a connected note held after MIDI input arrives', (tester) async {
    final dir = Directory.systemTemp.createTempSync('sl_midi_state');
    addTearDown(() {
      if (dir.existsSync()) dir.deleteSync(recursive: true);
    });

    final device = MidiDevice('usb-1', 'Test USB Piano', MidiDeviceType.serial, false);
    final native = _FakeMidiPlatform(devices: [device]);
    MidiCommand.setPlatformOverride(native);

    final state = (await tester.runAsync(() => AppState.create(dir)))!;
    await tester.runAsync(() => state.midi.refresh());
    final discovered = state.midi.devices.singleWhere((d) => d.id == device.id);
    await tester.runAsync(() => state.midi.connect(discovered));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));

    native.emitNoteOn(60, 100);
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));

    expect(state.midi.held, contains(60));
    state.midi.dispose();
    native.close();
  });
}

class _FakeMidiPlatform extends MidiCommandPlatform {
  _FakeMidiPlatform({List<MidiDevice> devices = const []}) : _devices = devices;

  final List<MidiDevice> _devices;
  final StreamController<MidiPacket> _rx = StreamController<MidiPacket>.broadcast();
  final StreamController<MidiSetupChange> _setup = StreamController<MidiSetupChange>.broadcast();

  @override
  Future<List<MidiDevice>?> get devices async => _devices;

  @override
  Future<void> connectToDevice(MidiDevice device, {List<MidiPort>? ports}) async {
    device.setConnectionState(MidiConnectionState.connected);
  }

  @override
  void disconnectDevice(MidiDevice device) {
    device.setConnectionState(MidiConnectionState.disconnected);
  }

  @override
  void sendData(Uint8List data, {int? timestamp, String? deviceId}) {}

  @override
  Stream<MidiPacket>? get onMidiDataReceived => _rx.stream;

  @override
  Stream<MidiSetupChange>? get onMidiSetupChanged => _setup.stream;

  @override
  void teardown() {
    if (!_rx.isClosed) unawaited(_rx.close());
    if (!_setup.isClosed) unawaited(_setup.close());
  }

  void close() => teardown();

  void emitNoteOn(int note, int velocity) {
    _rx.add(MidiPacket(Uint8List.fromList([0x90, note, velocity]), 0, _devices.first));
  }
}

class _FakeBleTransport extends MidiBleTransport {
  final StreamController<MidiPacket> _rx = StreamController<MidiPacket>.broadcast();
  final StreamController<MidiSetupChange> _setup = StreamController<MidiSetupChange>.broadcast();
  final StreamController<String> _bluetooth = StreamController<String>.broadcast();

  final MidiDevice device = MidiDevice('ble-1', 'Test BLE Piano', MidiDeviceType.ble, false);

  bool _started = false;
  bool _scanning = false;

  @override
  Future<void> startBluetooth() async {
    _started = true;
    scheduleMicrotask(() => _bluetooth.add('poweredOn'));
  }

  @override
  Future<String> bluetoothState() async => _started ? 'poweredOn' : 'unknown';

  @override
  Stream<String> get onBluetoothStateChanged => _bluetooth.stream;

  @override
  Future<void> startScanningForBluetoothDevices() async {
    _scanning = true;
    _setup.add(MidiSetupChange.deviceAppeared);
  }

  @override
  void stopScanningForBluetoothDevices() {
    _scanning = false;
  }

  @override
  Future<List<MidiDevice>> get devices async => _scanning ? <MidiDevice>[device] : <MidiDevice>[];

  @override
  Future<void> connectToDevice(
    MidiDevice device, {
    List<MidiPort>? ports,
    Duration? timeout,
  }) async {
    device.setConnectionState(MidiConnectionState.connected);
  }

  @override
  void disconnectDevice(MidiDevice device) {
    device.setConnectionState(MidiConnectionState.disconnected);
  }

  @override
  void sendData(Uint8List data, {int? timestamp, String? deviceId}) {}

  @override
  Stream<MidiPacket> get onMidiDataReceived => _rx.stream;

  @override
  Stream<MidiSetupChange> get onMidiSetupChanged => _setup.stream;

  @override
  void teardown() {
    _scanning = false;
    _started = false;
  }

  void emitNoteOn(int note, int velocity) {
    _rx.add(MidiPacket(Uint8List.fromList([0x90, note, velocity]), 0, device));
  }
}
