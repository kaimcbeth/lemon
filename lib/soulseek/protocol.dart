// Low-level Soulseek protocol helpers: message packing/unpacking and a
// buffered TCP connection with "read exactly N bytes" semantics.
// Reference: Nicotine+ SLSKPROTOCOL.md (all integers are little-endian).

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

class Msg {
  final BytesBuilder _b = BytesBuilder(copy: false);

  Msg u8(int v) => this.._b.addByte(v & 0xff);
  Msg boolean(bool v) => u8(v ? 1 : 0);
  Msg u32(int v) {
    final d = ByteData(4)..setUint32(0, v & 0xffffffff, Endian.little);
    _b.add(d.buffer.asUint8List());
    return this;
  }

  Msg i32(int v) {
    final d = ByteData(4)..setInt32(0, v, Endian.little);
    _b.add(d.buffer.asUint8List());
    return this;
  }

  Msg u64(int v) {
    final d = ByteData(8)..setUint64(0, v, Endian.little);
    _b.add(d.buffer.asUint8List());
    return this;
  }

  Msg str(String s) {
    final bytes = utf8.encode(s);
    u32(bytes.length);
    _b.add(bytes);
    return this;
  }

  Msg raw(List<int> bytes) => this.._b.add(bytes);

  Uint8List get body => _b.toBytes();

  /// Length-prefixed message with a 32-bit code (server and peer messages).
  Uint8List frame32(int code) {
    final b = body;
    return (Msg()
          ..u32(b.length + 4)
          ..u32(code)
          ..raw(b))
        .body;
  }

  /// Length-prefixed message with an 8-bit code (peer init and distributed messages).
  Uint8List frame8(int code) {
    final b = body;
    return (Msg()
          ..u32(b.length + 1)
          ..u8(code)
          ..raw(b))
        .body;
  }
}

class ProtocolError implements Exception {
  ProtocolError(this.message);
  final String message;
  @override
  String toString() => message;
}

class Reader {
  Reader(this.d);
  final Uint8List d;
  int o = 0;

  bool get done => o >= d.length;
  int get remaining => d.length - o;

  void _need(int n) {
    if (o + n > d.length) throw ProtocolError('message too short');
  }

  int u8() {
    _need(1);
    return d[o++];
  }

  bool boolean() => u8() != 0;

  int u16() {
    _need(2);
    final v = ByteData.sublistView(d, o, o + 2).getUint16(0, Endian.little);
    o += 2;
    return v;
  }

  int u32() {
    _need(4);
    final v = ByteData.sublistView(d, o, o + 4).getUint32(0, Endian.little);
    o += 4;
    return v;
  }

  int i32() {
    _need(4);
    final v = ByteData.sublistView(d, o, o + 4).getInt32(0, Endian.little);
    o += 4;
    return v;
  }

  int u64() {
    _need(8);
    final v = ByteData.sublistView(d, o, o + 8).getUint64(0, Endian.little);
    o += 8;
    return v;
  }

  Uint8List bytes() {
    final n = u32();
    _need(n);
    final v = Uint8List.sublistView(d, o, o + n);
    o += n;
    return v;
  }

  String str() {
    final b = bytes();
    try {
      return utf8.decode(b);
    } catch (_) {
      return latin1.decode(b);
    }
  }

  /// IP addresses are sent as a little-endian uint32 of the reversed octets.
  String ip() {
    final v = u32();
    return '${(v >> 24) & 255}.${(v >> 16) & 255}.${(v >> 8) & 255}.${v & 255}';
  }

  Uint8List rest() {
    final v = Uint8List.sublistView(d, o);
    o = d.length;
    return v;
  }
}

class ConnectionClosed implements Exception {
  @override
  String toString() => 'connection closed';
}

/// A TCP connection you can read from with "give me exactly N bytes".
class ByteConn {
  ByteConn(this.socket) {
    try {
      socket.setOption(SocketOption.tcpNoDelay, true);
    } catch (_) {}
    _sub = socket.listen(_onData, onError: (_) => _markClosed(), onDone: _markClosed, cancelOnError: true);
  }

  final Socket socket;
  late final StreamSubscription<Uint8List> _sub;
  final List<Uint8List> _chunks = [];
  int _available = 0;
  Completer<void>? _waiter;
  bool closed = false;

  /// Who is on the other end (set once known).
  String? username;
  final Completer<void> done = Completer<void>();

  int get available => _available;

  void _onData(Uint8List data) {
    _chunks.add(data);
    _available += data.length;
    _wake();
  }

  void _wake() {
    final w = _waiter;
    _waiter = null;
    if (w != null && !w.isCompleted) w.complete();
  }

  void _markClosed() {
    if (closed) return;
    closed = true;
    _wake();
    if (!done.isCompleted) done.complete();
  }

  Future<void> _wait({Duration? timeout}) {
    _waiter ??= Completer<void>();
    final f = _waiter!.future;
    return timeout == null ? f : f.timeout(timeout);
  }

  Future<Uint8List> read(int n, {Duration? timeout}) async {
    while (_available < n) {
      if (closed) throw ConnectionClosed();
      await _wait(timeout: timeout);
    }
    return _take(n);
  }

  /// Whatever has arrived (waits for at least one byte). Null when closed.
  Future<Uint8List?> readSome({Duration? timeout}) async {
    while (_available == 0) {
      if (closed) return null;
      await _wait(timeout: timeout);
    }
    return _take(_available);
  }

  Uint8List _take(int n) {
    final out = Uint8List(n);
    var filled = 0;
    while (filled < n) {
      final c = _chunks.first;
      final want = n - filled;
      if (c.length <= want) {
        out.setRange(filled, filled + c.length, c);
        filled += c.length;
        _chunks.removeAt(0);
      } else {
        out.setRange(filled, n, c);
        _chunks[0] = Uint8List.sublistView(c, want);
        filled = n;
      }
    }
    _available -= n;
    return out;
  }

  Future<int> readU32({Duration? timeout}) async =>
      ByteData.sublistView(await read(4, timeout: timeout)).getUint32(0, Endian.little);

  Future<int> readU64({Duration? timeout}) async =>
      ByteData.sublistView(await read(8, timeout: timeout)).getUint64(0, Endian.little);

  /// Reads a length-prefixed message; returns its bytes (code included).
  Future<Uint8List> readMessage({Duration? timeout, int maxLength = 64 << 20}) async {
    final len = await readU32(timeout: timeout);
    if (len > maxLength) throw ProtocolError('message too large ($len bytes)');
    return read(len, timeout: timeout);
  }

  void send(List<int> bytes) {
    if (closed) return;
    try {
      socket.add(bytes);
    } catch (_) {
      _markClosed();
    }
  }

  Future<void> flush() async {
    try {
      await socket.flush();
    } catch (_) {
      _markClosed();
    }
  }

  void close() {
    _markClosed();
    try {
      _sub.cancel();
    } catch (_) {}
    socket.destroy();
  }
}

// ---- message codes ----
class ServerCode {
  static const login = 1,
      setWaitPort = 2,
      getPeerAddress = 3,
      connectToPeer = 18,
      fileSearch = 26,
      setStatus = 28,
      serverPing = 32,
      sharedFoldersFiles = 35,
      relogged = 41,
      haveNoParent = 71,
      embeddedMessage = 93,
      acceptChildren = 100,
      possibleParents = 102,
      branchLevel = 126,
      branchRoot = 127,
      resetDistributed = 130,
      cantConnectToPeer = 1001;
}

class PeerCode {
  static const sharedFileListRequest = 4,
      sharedFileListResponse = 5,
      fileSearchResponse = 9,
      userInfoRequest = 15,
      userInfoResponse = 16,
      folderContentsRequest = 36,
      folderContentsResponse = 37,
      transferRequest = 40,
      transferResponse = 41,
      queueUpload = 43,
      placeInQueueResponse = 44,
      uploadFailed = 46,
      uploadDenied = 50,
      placeInQueueRequest = 51;
}

/// A file as it appears in search results and share listings.
class SlskFile {
  SlskFile(this.path, this.size, {this.bitrate, this.duration, this.vbr = false, this.sampleRate, this.bitDepth});
  final String path; // backslash-separated
  final int size;
  final int? bitrate, duration, sampleRate, bitDepth;
  final bool vbr;

  String get name => path.split('\\').last;
  String get folder {
    final i = path.lastIndexOf('\\');
    return i < 0 ? '' : path.substring(0, i);
  }

  String get extension {
    final n = name;
    final i = n.lastIndexOf('.');
    return i < 0 ? '' : n.substring(i + 1).toLowerCase();
  }

  static SlskFile read(Reader r, {bool withPath = true}) {
    r.u8(); // code, always 1
    final path = r.str();
    final size = r.u64();
    r.str(); // extension (deprecated)
    final n = r.u32();
    int? br, dur, sr, bd;
    var vbr = false;
    for (var i = 0; i < n; i++) {
      final code = r.u32();
      final v = r.u32();
      switch (code) {
        case 0:
          br = v;
        case 1:
          dur = v;
        case 2:
          vbr = v == 1;
        case 4:
          sr = v;
        case 5:
          bd = v;
      }
    }
    return SlskFile(path, size, bitrate: br, duration: dur, vbr: vbr, sampleRate: sr, bitDepth: bd);
  }

  void write(Msg m, {String? asName}) {
    m
      ..u8(1)
      ..str(asName ?? path)
      ..u64(size)
      ..str('');
    final attrs = <(int, int)>[
      if (bitrate != null) (0, bitrate!),
      if (duration != null) (1, duration!),
      if (bitrate != null) (2, vbr ? 1 : 0),
      if (sampleRate != null) (4, sampleRate!),
      if (bitDepth != null) (5, bitDepth!),
    ];
    m.u32(attrs.length);
    for (final (c, v) in attrs) {
      m
        ..u32(c)
        ..u32(v);
    }
  }
}

/// Parses a FileSearchResponse body (after the code), already zlib-decoded.
({String user, int token, List<SlskFile> files, bool freeSlot, int speed, int queue}) parseSearchResponse(
    Uint8List data) {
  final r = Reader(data);
  final user = r.str();
  final token = r.u32();
  final n = r.u32();
  final files = <SlskFile>[for (var i = 0; i < n; i++) SlskFile.read(r)];
  var free = true, speed = 0, queue = 0;
  if (!r.done) free = r.boolean();
  if (r.remaining >= 4) speed = r.u32();
  if (r.remaining >= 4) queue = r.u32();
  return (user: user, token: token, files: files, freeSlot: free, speed: speed, queue: queue);
}

Uint8List buildSearchResponse(String me, int token, List<SlskFile> files,
    {required bool freeSlot, required int speed, required int queue}) {
  final m = Msg()
    ..str(me)
    ..u32(token)
    ..u32(files.length);
  for (final f in files) {
    f.write(m);
  }
  m
    ..boolean(freeSlot)
    ..u32(speed)
    ..u32(queue)
    ..u32(0)
    ..u32(0);
  return (Msg()..raw(zlib.encode(m.body))).frame32(PeerCode.fileSearchResponse);
}
