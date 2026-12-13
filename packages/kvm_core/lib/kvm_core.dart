// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Phil Lindsay

/// Protocol kernel for GL.iNet GLKVM devices.
///
/// The device (GL-RM1 "Comet" and siblings) runs a PiKVM-derived daemon
/// (`kvmd`) plus a Janus WebRTC gateway. This package implements, without any
/// Flutter dependency, everything a native client needs to talk to it:
///
/// * [KvmdClient] - REST auth, device info, ATX power, MSD, streamer and HID
///   parameters.
/// * [KvmdEventsClient] - the `/api/ws` event channel (state + JSON HID
///   fallback).
/// * [HidCodec] - the binary HID framing used on the WebRTC data channel.
/// * [webCodeForUsbHidUsage] - physical key -> `KeyboardEvent.code` mapping.
/// * [JanusSignaling] - the Janus session/handle/watch/start message flow used
///   to receive the H.264/H.265 stream.
/// * [DeviceDiscovery] - local-network discovery: mDNS browse for the device's
///   Bonjour hostname plus an active kvmd probe of the local subnet.
library;

export 'src/cloud/gl_cloud.dart';
export 'src/discovery/discovery.dart';
export 'src/discovery/mdns.dart';
export 'src/discovery/probe.dart';
export 'src/discovery/subnet.dart';
export 'src/cloud/rsa.dart';
export 'src/hid/hid_codec.dart';
export 'src/hid/keyboard_actions.dart';
export 'src/hid/keyboard_layouts.dart';
export 'src/hid/keymap.dart';
export 'src/janus/janus_signaling.dart';
export 'src/kvmd/kvmd_client.dart';
export 'src/kvmd/kvmd_events.dart';
export 'src/model/kvmd_models.dart';
