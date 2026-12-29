using System;
using System.IO;
using System.IO.Compression;
using System.Linq;
using System.Reflection;
using System.Security.Cryptography;
using System.Threading;

namespace Aven.Setup
{
    internal static class Package
    {
        internal static Stream Resource(string name) => Assembly.GetExecutingAssembly().GetManifestResourceStream(name);
        internal static string[] Lines(string name)
        {
            using (var reader = new StreamReader(Resource(name)))
                return reader.ReadToEnd().TrimEnd().Replace("\r", "").Split('\n');
        }

        internal static readonly string[] Info = Lines("Config");
        internal static readonly string Version = Info[0];
        internal static readonly string Self = Assembly.GetExecutingAssembly().Location;
        internal static readonly string Local = Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData);
        internal static readonly string Channel = Info[3];
        internal static readonly bool Nightly = Channel == "nightly";
        internal static readonly string Product = Nightly ? "Aven Nightly" : "Aven";
        internal static readonly string ShortName = Nightly ? "Nightly" : "Aven";
        internal static readonly string Identity = Nightly ? "Quiddance.Aven.Nightly" : "Quiddance.Aven";
        internal static readonly string Manifest = Nightly ? "Nightly.json" : "Stable.json";

        internal static void Require(bool ok, string message)
        {
            if (!ok) throw new InvalidDataException(message);
        }

        // All output paths come from the bound payload.
        internal static string Destination(string root, string name)
        {
            Require(!name.Contains('\\') && !name.Contains(':') &&
                name.Split('/').All(s => s.Length > 0 && !s.EndsWith(".") && !s.EndsWith(" ")),
                "Unexpected installation path.");
            string path = Path.GetFullPath(Path.Combine(root, name));
            Require(path.StartsWith(root + "\\", StringComparison.OrdinalIgnoreCase), "Invalid installation path.");
            Directory.CreateDirectory(Path.GetDirectoryName(path));
            return path;
        }
    }

    // The ZIP central-directory offsets are relative to the end of the PE stub.
    internal sealed class Overlay : Stream
    {
        readonly Stream source;
        readonly long start;
        internal Overlay(Stream file, long offset) { source = file; start = offset; Position = 0; }
        public override bool CanRead => true;
        public override bool CanSeek => true;
        public override bool CanWrite => false;
        public override long Length => source.Length - start;
        public override long Position
        {
            get => source.Position - start;
            set
            {
                if (value < 0 || value > Length) throw new InvalidDataException();
                source.Position = start + value;
            }
        }
        public override long Seek(long offset, SeekOrigin origin)
        {
            Position = checked(offset + (origin == SeekOrigin.Begin ? 0 : origin == SeekOrigin.Current ? Position : Length));
            return Position;
        }
        public override int Read(byte[] buffer, int offset, int count) => source.Read(buffer, offset, count);
        public override void Flush() { }
        public override void Write(byte[] buffer, int offset, int count) => throw new NotSupportedException();
        public override void SetLength(long value) => throw new NotSupportedException();
    }

    internal sealed class Payload
    {
        readonly Action<int, string> report;
        readonly CancellationToken cancel;
        readonly byte[] buffer = new byte[131072];
        internal readonly ManualResetEventSlim Ready = new ManualResetEventSlim(true);

        internal Payload(CancellationToken token, Action<int, string> progress)
        {
            cancel = token;
            report = progress;
        }

        internal void Check()
        {
            cancel.ThrowIfCancellationRequested();
            Ready.Wait(cancel);
        }

        void Copy(Stream input, Stream output, long length, string expected = null, Action<long> tick = null)
        {
            using (var sha = SHA256.Create())
            {
                long count = 0;
                while (count < length)
                {
                    Check();
                    int read = input.Read(buffer, 0, (int)Math.Min(buffer.Length, length - count));
                    Package.Require(read > 0, "Incomplete setup package.");
                    if (expected != null) sha.TransformBlock(buffer, 0, read, null, 0);
                    output.Write(buffer, 0, read);
                    count += read;
                    tick?.Invoke(count);
                }
                if (expected != null)
                {
                    sha.TransformFinalBlock(Array.Empty<byte>(), 0, 0);
                    Package.Require(BitConverter.ToString(sha.Hash).Replace("-", "").ToLowerInvariant() == expected,
                        "File verification failed. Download setup again.");
                }
            }
        }

        void Extract(ZipArchiveEntry entry, string destination, string hash = null, Action<long> tick = null)
        {
            Package.Require(entry != null, "Missing runtime component.");
            using (var input = entry.Open())
            using (var output = new FileStream(destination, FileMode.CreateNew, FileAccess.Write))
                Copy(input, output, entry.Length, hash, tick);
        }

        internal void Browser(string root)
        {
            using (var file = File.OpenRead(Package.Self))
            {
                long offset = file.Length - long.Parse(Package.Info[1]);
                Package.Require(offset > 0, "The installer is incomplete.");
                using (var stub = new FileStream(Path.Combine(root, "Uninstall.exe"), FileMode.CreateNew))
                    Copy(file, stub, offset);
                using (var terms = Package.Resource("Terms"))
                using (var copy = new FileStream(Path.Combine(root, "Installation-terms.txt"), FileMode.CreateNew))
                    terms.CopyTo(copy);
                using (var stream = new Overlay(file, offset))
                {
                    Copy(stream, Stream.Null, stream.Length, Package.Info[2],
                        n => report((int)(n * 12 / stream.Length), "Verifying " + Package.Product));
                    stream.Position = 0;
                    using (var zip = new ZipArchive(stream, ZipArchiveMode.Read))
                    {
                        long total = zip.Entries.Sum(e => e.Length);
                        long done = 0;
                        foreach (var entry in zip.Entries)
                        {
                            Extract(entry, Package.Destination(root, entry.FullName), null,
                                n => report(12 + (int)((done + n) * 81 / total), "Installing " + Package.Product));
                            done += entry.Length;
                        }
                    }
                }
            }
        }
    }
}
