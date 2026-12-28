"""Build test inputs locally, including tiny uncompressed RAR4 and RAR5 files."""
import bz2
import gzip
import hashlib
import lzma
import os
from pathlib import Path
import struct
import subprocess
import sys
import tarfile
import zipfile
from zlib import crc32

root = Path(sys.argv[1])
os.chdir(root)
payload = "Hello from Unparcel!\n".encode()
name = b"hello.txt"
Path("hello.txt").write_bytes(payload)

# RAR 4.x, method 0x30 (store). HEAD_CRC is the low half of CRC32.
def rar4_header(kind, flags, body):
    header = struct.pack("<BHH", kind, flags, 7 + len(body)) + body
    return struct.pack("<H", crc32(header) & 0xffff) + header


file_body = struct.pack("<IIBIIBBHI", len(payload), len(payload), 3, crc32(payload),
                        0x50210000, 20, 0x30, len(name), 0o100644) + name
Path("legacy.rar").write_bytes(b"Rar!\x1a\x07\x00" + rar4_header(0x73, 0, bytes(6))
    + rar4_header(0x74, 0x8000, file_body) + payload + rar4_header(0x7b, 0x4000, b""))

# RAR 5.0. All variable-size integers in this fixture fit in one byte.
def rar5_header(body):
    header = bytes([len(body)]) + body
    return struct.pack("<I", crc32(header)) + header


entry = bytes([2, 2, len(payload), 4, len(payload), 32]) + struct.pack("<I", crc32(payload))
entry += bytes([0, 0, len(name)]) + name
Path("modern.rar").write_bytes(b"Rar!\x1a\x07\x01\x00" + rar5_header(bytes([1, 0, 0]))
    + rar5_header(entry) + payload + rar5_header(bytes([5, 0, 0])))

for kind, extension in [("7zip", "7z"), ("cpio", "cpio"), ("xar", "xar")]:
    subprocess.run(["/usr/bin/tar", "--format=" + kind, "-cf", "sample." + extension, "hello.txt"], check=True)
subprocess.run(["/usr/bin/tar", "--format=zip", "--options", "zip:encryption=aes256", "--passphrase",
                "sugar", "-cf", "aes.zip", "hello.txt"], check=True)
Path("hello.txt.Z").write_bytes(subprocess.check_output(["/usr/bin/compress", "-c", "hello.txt"]))
subprocess.run(["/usr/bin/zip", "-q", "-P", "sugar", "locked.zip", "hello.txt"], check=True)

for extension, mode in [("tar", ""), ("tar.gz", "gz"), ("tbz2", "bz2"), ("tar.xz", "xz")]:
    with tarfile.open("sample." + extension, "w:" + mode) as tar:
        tar.add("hello.txt")

for extension, compress in [("gz", gzip.compress), ("bz2", bz2.compress), ("xz", lzma.compress),
                            ("lzma", lambda b: lzma.compress(b, format=lzma.FORMAT_ALONE))]:
    Path("hello.txt." + extension).write_bytes(compress(payload))

def make_zip(filename, paths):
    with zipfile.ZipFile(filename, "w", zipfile.ZIP_DEFLATED) as archive:
        for path in paths:
            archive.writestr(path, payload)


make_zip("Photos.zip", ["Photos/", "Photos/hello.txt"])
make_zip("sample.zip", ["hello.txt", "docs/海岸/🦦.txt", "empty/"])
make_zip("combining.zip", ["../\u0301outside"])
make_zip("escape.zip", ["hello.txt", "../outside"])
make_zip("backslash.zip", ["..\\outside"])
make_zip("absolute.zip", ["/outside"])
make_zip("drive.zip", ["C:\\outside"])
make_zip("duplicate.zip", ["hello.txt", "./hello.txt"])
make_zip("deep.zip", ["a/b/c/d.txt"])
make_zip("Photo.app.zip", ["hello.txt"])
with zipfile.ZipFile("many.zip", "w", zipfile.ZIP_DEFLATED) as archive:
    archive.writestr("large.txt", b"u" * 2_000_000)

for filename, kind in [("link.tar", tarfile.SYMTYPE), ("hard.tar", tarfile.LNKTYPE),
                       ("pipe.tar", tarfile.FIFOTYPE)]:
    with tarfile.open(filename, "w") as tar:
        tar.add("hello.txt")
        item = tarfile.TarInfo("special")
        item.type = kind
        item.linkname = "hello.txt"
        tar.addfile(item)

Path("corrupt.7z").write_bytes(Path("sample.7z").read_bytes()[:25])
Path("truncated.zip").write_bytes(Path("sample.zip").read_bytes()[:-22])
Path("invalid.zip").write_bytes(b"invalid")
Path("invalid.gz").write_bytes(b"plain text")
with zipfile.ZipFile("bad-crc.zip", "w") as archive:
    archive.writestr("hello.txt", payload)
broken = Path("bad-crc.zip")
broken.write_bytes(broken.read_bytes().replace(b"Hello", b"Oops!"))
subprocess.run(["/usr/bin/xattr", "-w", "com.apple.quarantine", "0081;64646464;UnparcelTests;", "sample.zip"], check=True)

# A stored file split across three actual RAR volumes. Each volume has
# its own signature, main header, split flags, block CRCs and end record.
for i, chunk in enumerate([payload[:7], payload[7:14], payload[14:]]):
    more = i < 2
    crc = crc32(chunk if more else payload)
    body = struct.pack("<IIBIIBBHI", len(chunk), len(payload), 3, crc,
                       0x50210000, 20, 0x30, len(name), 0o100644) + name
    flags = 0x8000 | int(i > 0) | (2 if more else 0)
    def volume4(main):
        return (b"Rar!\x1a\x07\x00" + rar4_header(0x73, main, bytes(6))
                + rar4_header(0x74, flags, body) + chunk + rar4_header(0x7b, 0x4000 + int(more), b""))

    Path(f"Family.part{i+1}.rar").write_bytes(volume4(0x11 if i else 0x111))
    Path(["Classic.rar", "Classic.r00", "Classic.r01"][i]).write_bytes(volume4(1 if i else 0x101))
    file = bytes([2, 2 | (8 if i else 0) | (16 if more else 0), len(chunk), 4, len(payload), 32])
    file += struct.pack("<I", crc) + bytes([0, 0, len(name)]) + name
    part = (b"Rar!\x1a\x07\x01\x00" + rar5_header(bytes([1, 0, 3, i]) if i else bytes([1, 0, 1]))
            + rar5_header(file) + chunk + rar5_header(bytes([5, 0, int(more)])))
    Path(f"Camera.part{i+1:02}.rar").write_bytes(part)
    if i != 0:
        Path(f"NoFirst.part{i+1}.rar").write_bytes(part)
    if i != 1:
        Path(f"Gap.part{i+1:02}.rar").write_bytes(part)
    if i != 2:
        Path(f"Short.part{i+1}.rar").write_bytes(part)
    Path(f"Swapped.part{[1,3,2][i]}.rar").write_bytes(part)
    if i != 1:
        Path(f"Link.part{i+1}.rar").write_bytes(part)

Path("Link.part2.rar").symlink_to("Camera.part02.rar")
subprocess.run(["/usr/bin/xattr", "-w", "com.apple.quarantine", "0081;64646464;UnparcelTests;", "Camera.part02.rar"], check=True)
seven = Path("sample.7z").read_bytes()
for i, block in enumerate([seven[:40], seven[40:80], seven[80:]]):
    Path(f"Travel.7z.{i+1:03}").write_bytes(block)
    if i != 2:
        Path(f"Last.7z.{i+1:03}").write_bytes(block)

# Small, reproducible 7z archives using public test credentials. The fixture
# encoder uses Python's LZMA2 and OpenSSL, independent of the app's decoder.

def vint(n):
    for extra in range(8):
        if n < 1 << (7 * (extra + 1)):
            mask = (256 - (256 >> extra)) & 255
            return bytes([mask | (n >> (8 * extra))]) + n.to_bytes(8, "little")[:extra]
    return b"\xff" + struct.pack("<Q", n)


def checksum(data):
    return struct.pack("<I", crc32(data))


def protected_7z(encrypt_names, compress_data=True, solid=False):
    salt = b"" if solid else b"TestSalt"
    iv = b"Example IV 12345"
    rounds = 19
    digest = hashlib.sha256()
    for i in range(1 << rounds):
        digest.update(salt + "sugar".encode("utf-16le") + struct.pack("<Q", i))
    key = digest.hexdigest()

    def encode(data, offset, compress):
        packed = lzma.compress(data, format=lzma.FORMAT_RAW,
                 filters=[{"id": lzma.FILTER_LZMA2, "dict_size": 1 << 20}]) if compress else data
        cipher = subprocess.check_output(["/usr/bin/openssl", "enc", "-aes-256-cbc",
            "-K", key, "-iv", iv.hex(), "-nopad"], input=packed + bytes(-len(packed) % 16))
        props = (bytes([rounds | 0x40, 0x0f]) if not salt else bytes([rounds | 0xc0, 0x7f])) + salt + iv
        aes = b"\x24\x06\xf1\x07\x01" + vint(len(props)) + props
        folder = b"\x02" + aes + b"\x21\x21\x01\x10\x01\x00" if compress else b"\x01" + aes
        streams = b"\x06" + vint(offset) + b"\x01\x09" + vint(len(cipher)) + b"\x00"
        streams += b"\x07\x0b\x01\x00" + folder + b"\x0c" + vint(len(packed))
        if compress:
            streams += vint(len(data))
        streams += b"\x0a\x01" + checksum(data) + b"\x00\x08\x00\x00"
        return cipher, streams

    if solid:
        # A non-block-aligned read across several input buffers, two files
        # in a single packed stream and per-file substream CRCs.
        content = payload + hashlib.shake_256(b"Unparcel solid test").digest(320_000)
        packs, streams = encode(content, 0, True)
        streams = streams[:-10] + b"\x00\x08\x0d\x02\x09" + vint(len(payload)) + b"\x0a\x01"
        streams += checksum(payload) + checksum(content[len(payload):]) + b"\x00\x00"
        filenames = b"\x00" + "hello.txt\x00photos.bin\x00".encode("utf-16le")
        header = b"\x01\x04" + streams + b"\x05\x02\x11" + vint(len(filenames)) + filenames + b"\x00\x00"
        # Unencrypted, LZMA-compressed file names, as with 7z's default header compression.
        packed = lzma.compress(header, format=lzma.FORMAT_RAW,
                 filters=[{"id": lzma.FILTER_LZMA1, "dict_size": 1 << 20}])
        descriptor = b"\x17\x06" + vint(len(packs)) + b"\x01\x09" + vint(len(packed)) + b"\x00"
        descriptor += b"\x07\x0b\x01\x00\x01\x23\x03\x01\x01\x05\x5d\x00\x00\x10\x00\x0c"
        descriptor += vint(len(header)) + b"\x0a\x01" + checksum(header) + b"\x00\x00"
        packs += packed
        start = struct.pack("<QQ", len(packs), len(descriptor)) + checksum(descriptor)
        return b"7z\xbc\xaf\x27\x1c\x00\x04" + checksum(start) + start + packs + descriptor
    packs, streams = encode(payload, 0, compress_data)
    filenames = b"\x00" + "hello.txt\x00".encode("utf-16le")
    header = b"\x01\x04" + streams + b"\x05\x01\x11" + vint(len(filenames)) + filenames + b"\x00\x00"
    if encrypt_names:
        block, encoded = encode(header, len(packs), True)
        header = b"\x17" + encoded
        packs += block
    start = struct.pack("<QQ", len(packs), len(header)) + checksum(header)
    return b"7z\xbc\xaf\x27\x1c\x00\x04" + checksum(start) + start + packs + header


Path("protected.7z").write_bytes(protected_7z(False))
Path("stored.7z").write_bytes(protected_7z(False, False))
hidden = protected_7z(True)
Path("hidden.7z").write_bytes(hidden)
for i, block in enumerate([hidden[:45], hidden[45:90], hidden[90:]]):
    Path(f"Secret.7z.{i+1:03}").write_bytes(block)

solid = protected_7z(False, solid=True)
for i in range(0, len(solid), 100_003):
    Path(f"Solid.7z.{i // 100_003 + 1:03}").write_bytes(solid[i:i + 100_003])

# Files ending exactly at a volume boundary require a different RAR4 path.
for index in range(3):
    filename = f"file{index}.txt".encode()
    file_body = struct.pack("<IIBIIBBHI", len(payload), len(payload), 3, crc32(payload),
                            0x50210000, 20, 0x30, len(filename), 0o100644) + filename
    main = rar4_header(0x73, 0x11 if index else 0x111, bytes(6))
    end = rar4_header(0x7b, 0x4000 + int(index < 2), b"")
    Path(f"Albums.part{index+1}.rar").write_bytes(b"Rar!\x1a\x07\x00" + main
        + rar4_header(0x74, 0x8000, file_body) + payload + end)
