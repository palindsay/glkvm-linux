// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Phil Lindsay

/// Typed views over the JSON the device returns.
///
/// Field names are taken from the firmware's own client
/// (`usr/share/kvmd/glweb/assets/index-*.js`) and the PiKVM `kvmd` API; see
/// `docs/PROTOCOL.md` in the repository root. Anything the device omits stays
/// null rather than being invented.
library;

/// `/api/info` result. The shape differs by model and firmware, so unknown
/// keys are kept in [raw].
class KvmdInfo {
  const KvmdInfo({
    required this.raw,
    this.meta,
    this.hw,
    this.streamer,
    this.hid,
    this.atx,
  });

  final Map<String, dynamic> raw;
  final Map<String, dynamic>? meta;
  final Map<String, dynamic>? hw;
  final Map<String, dynamic>? streamer;
  final Map<String, dynamic>? hid;
  final Map<String, dynamic>? atx;

  factory KvmdInfo.fromJson(Map<String, dynamic> json) {
    Map<String, dynamic>? sub(String key) {
      final value = json[key];
      return value is Map<String, dynamic> ? value : null;
    }

    return KvmdInfo(
      raw: json,
      meta: sub('meta'),
      hw: sub('hw'),
      streamer: sub('streamer'),
      hid: sub('hid'),
      atx: sub('atx'),
    );
  }

  String? get serverVersion => meta?['server']?['version'] as String?;
  String? get model => hw?['model'] as String?;
  String? get firmwareVersion => meta?['server']?['version'] as String?;

  /// Whether the streamer currently has an active HDMI source.
  bool get sourceOnline {
    final source = streamer?['source'];
    return source is Map && source['online'] == true;
  }

  /// Resolution reported by the streamer, e.g. "1920x1080".
  String? get resolution {
    final source = streamer?['source'];
    if (source is! Map) return null;
    final w = source['resolution']?['width'];
    final h = source['resolution']?['height'];
    return (w is num && h is num) ? '${w.toInt()}x${h.toInt()}' : null;
  }

  /// True when the device advertises an absolute mouse (tablet) mode.
  bool get hasAbsoluteMouse {
    final mouse = hid?['mouse'];
    return mouse is Map && mouse['absolute'] == true;
  }

  @override
  String toString() => 'KvmdInfo(model: $model, version: $serverVersion)';
}

/// `/api/atx` / `atx` event state.
class AtxState {
  const AtxState({this.enabled, this.busy, this.power});

  final bool? enabled;
  final bool? busy;
  final bool? power;

  factory AtxState.fromJson(Map<String, dynamic> json) => AtxState(
    enabled: json['enabled'] as bool?,
    busy: json['busy'] as bool?,
    power: json['leds']?['power'] as bool?,
  );

  bool get isOn => power == true;
}

/// `hid` event state - keyboard/mouse availability.
class HidState {
  const HidState({
    this.online,
    this.busy,
    this.connected,
    this.keyboardOnline,
    this.mouseOnline,
    this.absoluteMouse,
  });

  final bool? online;
  final bool? busy;
  final bool? connected;
  final bool? keyboardOnline;
  final bool? mouseOnline;
  final bool? absoluteMouse;

  factory HidState.fromJson(Map<String, dynamic> json) {
    final keyboard = json['keyboard'];
    final mouse = json['mouse'];
    return HidState(
      online: json['online'] as bool?,
      busy: json['busy'] as bool?,
      connected: keyboard is Map ? keyboard['connected'] as bool? : null,
      keyboardOnline: keyboard is Map ? keyboard['online'] as bool? : null,
      mouseOnline: mouse is Map ? mouse['online'] as bool? : null,
      absoluteMouse: mouse is Map ? mouse['absolute'] as bool? : null,
    );
  }

  bool get usable => online == true && busy != true;
}

/// `streamer` event state.
class StreamerState {
  const StreamerState({this.online, this.width, this.height, this.fps});

  final bool? online;
  final int? width;
  final int? height;
  final double? fps;

  factory StreamerState.fromJson(Map<String, dynamic> json) {
    final source = json['source'];
    final res = source is Map ? source['resolution'] : null;
    return StreamerState(
      online: source is Map ? source['online'] as bool? : null,
      width: res is Map ? (res['width'] as num?)?.toInt() : null,
      height: res is Map ? (res['height'] as num?)?.toInt() : null,
      fps: (json['streamer']?['fps'] as num?)?.toDouble(),
    );
  }
}

/// Virtual media state from `/api/msd`.
class MsdState {
  const MsdState({
    this.enabled,
    this.online,
    this.busy,
    this.image,
    this.cdrom,
    this.rw,
    this.connected,
    this.images = const [],
    this.free,
  });

  final bool? enabled;
  final bool? online;
  final bool? busy;

  /// Image currently presented to the target, if any.
  final String? image;
  final bool? cdrom;
  final bool? rw;
  final bool? connected;

  /// Stored image names, sorted.
  final List<String> images;

  /// Free bytes reported by the device, if any.
  final int? free;

  factory MsdState.fromJson(Map<String, dynamic> json) {
    final storage = json['storage'];
    final images = <String>[];
    int? free;
    if (storage is Map) {
      free = (storage['free'] as num?)?.toInt();
      final stored = storage['images'];
      if (stored is Map) {
        for (final name in stored.keys) {
          images.add('$name');
        }
      }
    }
    images.sort();
    final drive = json['drive'];
    return MsdState(
      enabled: json['enabled'] as bool?,
      online: json['online'] as bool?,
      busy: json['busy'] as bool?,
      image: drive is Map ? drive['image'] as String? : null,
      cdrom: drive is Map ? drive['cdrom'] as bool? : null,
      rw: drive is Map ? drive['rw'] as bool? : null,
      connected: drive is Map ? drive['connected'] as bool? : null,
      images: images,
      free: free,
    );
  }

  @override
  String toString() => 'MsdState(image: $image, images: ${images.length})';
}

/// An error returned by the device, either as `{"ok": false, "error": ...}`
/// or as a raw HTTP failure.
class KvmdException implements Exception {
  KvmdException(this.message, {this.statusCode, this.error});

  final String message;
  final int? statusCode;
  final String? error;

  @override
  String toString() => 'KvmdException($statusCode): $message';
}
