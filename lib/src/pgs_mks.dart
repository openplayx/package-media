import 'dart:convert';
import 'dart:typed_data';

/// Wraps a raw Blu-ray PGS (`.sup`) byte stream into a minimal Matroska (`.mks`)
/// subtitle container (`S_HDMV/PGS`) with one `SimpleBlock` per display set.
///
/// Raw `.sup` files store each PGS segment (`PCS`, `WDS`, `PDS`, `ODS`, `END`)
/// as a separate keyframe packet sharing the same PTS. Both libavformat's `sup`
/// demuxer and libmpv's in-cache seek land on the *last* keyframe with
/// `pts <= target` (the trailing `END` segment), skipping the preceding
/// `PCS/WDS/PDS/ODS` segments and dropping the subtitle after backward seeks.
/// Coalescing each display set into a single Matroska block fixes seeking across
/// all platforms without native dependencies.
///
/// Returns `null` if [supBytes] is not a valid PGS `.sup` stream.
Uint8List? pgsSupToMks(Uint8List supBytes) {
  if (supBytes.length < 13 || supBytes[0] != 0x50 || supBytes[1] != 0x47) {
    return null;
  }

  final displaySets = <_PgsDisplaySet>[];
  var currentPayload = BytesBuilder(copy: false);
  int? currentPtsMs;
  var offset = 0;

  while (offset < supBytes.length) {
    if (offset + 13 > supBytes.length) return null;
    if (supBytes[offset] != 0x50 || supBytes[offset + 1] != 0x47) {
      return null;
    }
    final pts90k =
        (supBytes[offset + 2] << 24) |
        (supBytes[offset + 3] << 16) |
        (supBytes[offset + 4] << 8) |
        supBytes[offset + 5];
    final segType = supBytes[offset + 10];
    final segLen = (supBytes[offset + 11] << 8) | supBytes[offset + 12];
    final payloadStart = offset + 13;
    final payloadEnd = payloadStart + segLen;
    if (payloadEnd > supBytes.length) return null;

    currentPtsMs ??= (pts90k / 90.0).round();
    // Matroska S_HDMV/PGS stores [segType (1B), segLen (2B BE), payload].
    currentPayload.add(Uint8List.sublistView(supBytes, offset + 10, payloadEnd));

    if (segType == 0x80) {
      displaySets.add(_PgsDisplaySet(currentPtsMs, currentPayload.takeBytes()));
      currentPayload = BytesBuilder(copy: false);
      currentPtsMs = null;
    }
    offset = payloadEnd;
  }

  if (currentPtsMs != null && currentPayload.isNotEmpty) {
    displaySets.add(_PgsDisplaySet(currentPtsMs, currentPayload.takeBytes()));
  }
  if (displaySets.isEmpty) return null;

  final ebmlHeader = _element(0x1A45DFA3, [
    _uintElement(0x4286, 1), // EBMLVersion
    _uintElement(0x42F7, 1), // EBMLReadVersion
    _uintElement(0x42F2, 4), // EBMLMaxIDLength
    _uintElement(0x42F3, 8), // EBMLMaxSizeLength
    _stringElement(0x4282, 'matroska'), // DocType
    _uintElement(0x4287, 2), // DocTypeVersion
    _uintElement(0x4285, 2), // DocTypeReadVersion
  ]);

  final maxPtsMs = displaySets.fold<int>(
    0,
    (prev, ds) => ds.ptsMs > prev ? ds.ptsMs : prev,
  );
  final info = _element(0x1549A966, [
    _uintElement(0x2AD7B1, 1000000), // TimestampScale = 1ms
    _float64Element(0x4489, (maxPtsMs + 1000).toDouble()), // Duration
  ]);

  final trackEntry = _element(0xAE, [
    _uintElement(0xD7, 1), // TrackNumber = 1
    _uintElement(0x73C5, 1), // TrackUID = 1
    _uintElement(0x83, 0x11), // TrackType = subtitle (17)
    _stringElement(0x86, 'S_HDMV/PGS'), // CodecID
  ]);
  final tracks = _element(0x1654AE6B, [trackEntry]);

  final segmentChildren = <Uint8List>[info, tracks];
  for (final ds in displaySets) {
    final block = BytesBuilder(copy: false)
      ..addByte(0x81) // Track 1 VINT
      ..addByte(0x00) // Relative timestamp high byte (0)
      ..addByte(0x00) // Relative timestamp low byte (0)
      ..addByte(0x80) // Keyframe flag
      ..add(ds.payload);
    final cluster = _element(0x1F43B675, [
      _uintElement(0xE7, ds.ptsMs), // Cluster Timestamp (ms)
      _rawElement(0xA3, block.takeBytes()), // SimpleBlock
    ]);
    segmentChildren.add(cluster);
  }

  final segment = _element(0x18538067, segmentChildren);
  final out = BytesBuilder(copy: false)
    ..add(ebmlHeader)
    ..add(segment);
  return out.takeBytes();
}

class _PgsDisplaySet {
  const _PgsDisplaySet(this.ptsMs, this.payload);
  final int ptsMs;
  final Uint8List payload;
}

Uint8List _encodeId(int id) {
  if (id <= 0xFF) return Uint8List.fromList([id]);
  if (id <= 0xFFFF) return Uint8List.fromList([id >> 8, id & 0xFF]);
  if (id <= 0xFFFFFF) {
    return Uint8List.fromList([(id >> 16) & 0xFF, (id >> 8) & 0xFF, id & 0xFF]);
  }
  return Uint8List.fromList([
    (id >> 24) & 0xFF,
    (id >> 16) & 0xFF,
    (id >> 8) & 0xFF,
    id & 0xFF,
  ]);
}

Uint8List _encodeVintSize(int size) {
  if (size < 0x7F) {
    return Uint8List.fromList([0x80 | size]);
  }
  if (size < 0x3FFF) {
    return Uint8List.fromList([0x40 | (size >> 8), size & 0xFF]);
  }
  if (size < 0x1FFFFF) {
    return Uint8List.fromList([
      0x20 | (size >> 16),
      (size >> 8) & 0xFF,
      size & 0xFF,
    ]);
  }
  if (size < 0x0FFFFFFF) {
    return Uint8List.fromList([
      0x10 | (size >> 24),
      (size >> 16) & 0xFF,
      (size >> 8) & 0xFF,
      size & 0xFF,
    ]);
  }
  final out = Uint8List(8);
  out[0] = 0x01;
  for (var i = 7; i >= 1; i--) {
    out[i] = size & 0xFF;
    size >>= 8;
  }
  return out;
}

Uint8List _rawElement(int id, Uint8List body) {
  final out = BytesBuilder(copy: false)
    ..add(_encodeId(id))
    ..add(_encodeVintSize(body.length))
    ..add(body);
  return out.takeBytes();
}

Uint8List _element(int id, List<Uint8List> children) {
  var total = 0;
  for (final c in children) {
    total += c.length;
  }
  final out = BytesBuilder(copy: false)
    ..add(_encodeId(id))
    ..add(_encodeVintSize(total));
  for (final c in children) {
    out.add(c);
  }
  return out.takeBytes();
}

Uint8List _uintElement(int id, int value) {
  if (value == 0) return _rawElement(id, Uint8List.fromList([0]));
  final bytes = <int>[];
  var v = value;
  while (v > 0) {
    bytes.add(v & 0xFF);
    v >>= 8;
  }
  return _rawElement(id, Uint8List.fromList(bytes.reversed.toList()));
}

Uint8List _stringElement(int id, String value) =>
    _rawElement(id, Uint8List.fromList(ascii.encode(value)));

Uint8List _float64Element(int id, double value) {
  final bd = ByteData(8)..setFloat64(0, value, Endian.big);
  return _rawElement(id, bd.buffer.asUint8List());
}
