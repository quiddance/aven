using Microsoft.Win32;
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Runtime.Serialization;
using System.Runtime.Serialization.Json;
using System.Security.AccessControl;
using System.Security.Principal;

namespace Aven.Setup
{
    internal static class Installation
    {
        internal static readonly string Root = Path.Combine(Package.Local, "Programs", "Aven Nightly");
        internal static readonly string App = Path.Combine(Root, "Application");
        internal static readonly string Exe = Path.Combine(App, "Aven.exe");
        internal static readonly string Uninstaller = Path.Combine(App, "Uninstall.exe");
        static readonly string Previous = Path.Combine(Root, "Previous");
        static readonly string Link = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.Programs), "Aven Nightly.lnk");
        const string Key = @"Software\Microsoft\Windows\CurrentVersion\Uninstall\Quiddance.Aven.Nightly";
        const string Marker = ".aven-nightly-files";
        const string Busy = "Quit Aven Nightly, then try again.";
        const string Unknown = "Unexpected files in the installation. No replacement was made.";
        const FileSystemRights Rights = (FileSystemRights)0x1200A9;
        const InheritanceFlags Inherit = InheritanceFlags.ContainerInherit | InheritanceFlags.ObjectInherit;
        static readonly SecurityIdentifier[] Capabilities = Package.Info.Skip(5).Select(s => new SecurityIdentifier(s)).ToArray();

        internal static void PlainDirectory(string path)
        {
            var dir = new DirectoryInfo(path);
            Package.Require(!dir.FullName.StartsWith(@"\\"), "A local installation folder is required.");
            for (var p = dir; p != null; p = p.Parent)
                if (p.Exists) Package.Require((p.Attributes & FileAttributes.ReparsePoint) == 0, Unknown);
            dir.Create();
        }

        // Only ever grant access on our new empty application tree. All files
        // are created there so they inherit the same read/execute permissions.
        static void Grant(string path)
        {
            var acl = Directory.GetAccessControl(path);
            foreach (var sid in Capabilities)
                acl.AddAccessRule(new FileSystemAccessRule(sid, Rights, Inherit, PropagationFlags.None, AccessControlType.Allow));
            Directory.SetAccessControl(path, acl);
        }

        static IEnumerable<string> PlainEntries(string root, bool verifyAccess)
        {
            var pending = new Stack<FileSystemInfo>();
            pending.Push(new DirectoryInfo(root));
            while (pending.Count != 0)
            {
                var item = pending.Pop();
                bool directory = item is DirectoryInfo;
                using (AvenInstallAccessFiles.Hold(item.FullName, directory))
                {
                    if (verifyAccess)
                    {
                        FileSystemSecurity acl = directory ? (FileSystemSecurity)Directory.GetAccessControl(item.FullName)
                                                           : File.GetAccessControl(item.FullName);
                        var rules = acl.GetAccessRules(true, true, typeof(SecurityIdentifier)).Cast<FileSystemAccessRule>();
                        foreach (var sid in Capabilities)
                            Package.Require(rules.Any(rule => sid.Equals(rule.IdentityReference) &&
                                rule.AccessControlType == AccessControlType.Allow && (rule.FileSystemRights & Rights) == Rights &&
                                rule.PropagationFlags == PropagationFlags.None && (!directory || (rule.InheritanceFlags & Inherit) == Inherit)),
                                "Windows could not verify sandbox access.");
                    }
                    if (directory)
                        foreach (var child in ((DirectoryInfo)item).EnumerateFileSystemInfos()) pending.Push(child);
                    if (item.FullName != root) yield return item.FullName.Substring(root.Length + 1);
                }
            }
        }

        static string[] Contents(string root, bool verify)
        {
            return PlainEntries(root, verify).Where(s => s != Marker).OrderBy(s => s, StringComparer.Ordinal).ToArray();
        }

        static void OwnTree(string path)
        {
            var names = Contents(path, false);
            Package.Require(names.Contains("Aven.exe") && names.Contains("Uninstall.exe") && names.Contains("Nightly.json")
                && File.Exists(Path.Combine(path, Marker)) && File.ReadAllLines(Path.Combine(path, Marker)).SequenceEqual(names), Unknown);
        }

        static void CheckClosed()
        {
            if (!Directory.Exists(App)) return;
            OwnTree(App);
            foreach (var proc in Process.GetProcessesByName("Aven"))
                using (proc)
                {
                    try { Package.Require(!String.Equals(proc.MainModule.FileName, Exe, StringComparison.OrdinalIgnoreCase), Busy); }
                    catch (InvalidOperationException) { } // Already exited.
                    catch (System.ComponentModel.Win32Exception) { } // File access below remains authoritative.
                }
            foreach (string name in new[] { "Aven.exe", "chrome.dll", "Uninstall.exe" })
                try { using (File.Open(Path.Combine(App, name), FileMode.Open, FileAccess.Read, FileShare.None)) { } }
                catch (IOException) { throw new InvalidDataException(Busy); }
        }

        static void CheckShell(bool installed)
        {
            using (var key = Registry.CurrentUser.OpenSubKey(Key))
                Package.Require(key == null || (installed && (string)key.GetValue("InstallLocation") == App), Unknown);
            if (File.Exists(Link))
            {
                Package.Require(installed && (File.GetAttributes(Link) & FileAttributes.ReparsePoint) == 0, Unknown);
                dynamic link = Shortcut();
                Package.Require(String.Equals((string)link.TargetPath, Exe, StringComparison.OrdinalIgnoreCase), Unknown);
            }
        }

        static dynamic Shortcut()
        {
            dynamic shell = Activator.CreateInstance(Type.GetTypeFromProgID("WScript.Shell", true));
            return shell.CreateShortcut(Link);
        }

        static void Register(string version)
        {
            Directory.CreateDirectory(Path.GetDirectoryName(Link));
            dynamic link = Shortcut();
            link.TargetPath = Exe;
            link.WorkingDirectory = App;
            link.IconLocation = Path.Combine(App, "Aven.ico") + ",0";
            link.Description = "Aven Nightly";
            link.Save();
            using (var key = Registry.CurrentUser.CreateSubKey(Key))
            {
                key.SetValue("InstallLocation", App);
                key.SetValue("DisplayName", "Aven Nightly");
                key.SetValue("DisplayVersion", version);
                key.SetValue("Publisher", "Quiddance");
                key.SetValue("DisplayIcon", Path.Combine(App, "Aven.ico"));
                key.SetValue("UninstallString", "\"" + Uninstaller + "\" --uninstall");
                key.SetValue("NoModify", 1);
                key.SetValue("NoRepair", 1);
            }
        }

        static void Unregister()
        {
            File.Delete(Link);
            Registry.CurrentUser.DeleteSubKey(Key, false);
        }

        static void RememberAgreement()
        {
            if (Package.Accepted()) return;
            string temp = Path.Combine(Package.Cache, Path.GetRandomFileName());
            try
            {
                using (var receipt = new StreamWriter(new FileStream(temp, FileMode.CreateNew)))
                    receipt.Write(Package.Info[4]);
                File.Delete(Package.Receipt);
                File.Move(temp, Package.Receipt);
            }
            finally { File.Delete(temp); }
        }

        [DataContract]
        sealed class Identity
        {
            [DataMember(Name = "version", IsRequired = true)]
            public string Version { get; set; }
        }

        static string InstalledVersion()
        {
            using (var source = File.OpenRead(Path.Combine(App, "Nightly.json")))
            {
                var data = (Identity)new DataContractJsonSerializer(typeof(Identity)).ReadObject(source);
                Package.Require(Version.TryParse(data.Version, out _), Unknown);
                return data.Version;
            }
        }

        static string RetiredPath() => Path.Combine(Root, ".retired-" + Guid.NewGuid().ToString("N"));

        // Previous is exclusively a complete rollback. Only delete from retired
        // slots, keeping the file inventory until all listed children are gone.
        static bool Reclaim(string path)
        {
            try
            {
                string marker = Path.Combine(path, Marker);
                var entries = Contents(path, false);
                var owned = new HashSet<string>(File.ReadAllLines(marker), StringComparer.Ordinal);
                if (!owned.Contains("Aven.exe") || !owned.Contains("Uninstall.exe") || !entries.All(owned.Contains))
                    return false;
                bool complete = true;
                foreach (string name in entries.Reverse())
                {
                    string entry = Path.Combine(path, name);
                    try
                    {
                        if (Directory.Exists(entry)) Directory.Delete(entry);
                        else File.Delete(entry);
                    }
                    catch (IOException) { complete = false; }
                    catch (UnauthorizedAccessException) { complete = false; }
                }
                if (!complete) return false;
                File.Delete(marker);
                Directory.Delete(path);
                return true;
            }
            catch (IOException) { return false; }
            catch (UnauthorizedAccessException) { return false; }
            catch (InvalidOperationException) { return false; }
            catch (System.ComponentModel.Win32Exception) { return false; }
        }

        internal static bool Apply(Payload payload, bool remove, Action committing)
        {
            PlainDirectory(Root);
            foreach (var old in Directory.EnumerateDirectories(Root, ".retired-*"))
                if (Guid.TryParseExact(Path.GetFileName(old).Substring(".retired-".Length), "N", out _))
                    Reclaim(old);
            string retired = RetiredPath();
            if (Directory.Exists(Previous))
            {
                OwnTree(Previous);
                if (!Directory.Exists(App)) Directory.Move(Previous, App);
                else
                {
                    OwnTree(App);
                    CheckShell(true);
                    Register(InstalledVersion());
                    string interrupted = RetiredPath();
                    Directory.Move(Previous, interrupted);
                    Reclaim(interrupted);
                }
            }
            bool installed = Directory.Exists(App);
            Package.Require(installed || !remove, "Aven Nightly is already removed.");
            CheckClosed();
            CheckShell(installed);
            string oldVersion = installed ? InstalledVersion() : "";
            if (!remove && installed && Version.TryParse(oldVersion, out var prior))
                Package.Require(prior <= new Version(Package.Version), "A newer Nightly is installed. Download the latest installer.");
            string stage = Path.Combine(Root, ".install-" + Guid.NewGuid().ToString("N"));
            try
            {
                if (!remove)
                {
                    PlainDirectory(stage);
                    Grant(stage);
                    payload.Browser(stage);
                    payload.Components(stage);
                    payload.Check();
                    File.WriteAllLines(Path.Combine(stage, Marker), Contents(stage, true));
                    OwnTree(stage);
                }
                CheckClosed();
                CheckShell(installed);
                committing();
                if (!remove) RememberAgreement();
                if (installed) Directory.Move(App, Previous);
                try
                {
                    if (remove) Unregister();
                    else
                    {
                        Directory.Move(stage, App);
                        Register(Package.Version);
                    }
                    if (installed) Directory.Move(Previous, retired);
                }
                catch
                {
                    if (!remove && Directory.Exists(App) && !Directory.Exists(stage)) Directory.Move(App, stage);
                    if (installed)
                    {
                        Directory.Move(Previous, App);
                        Register(oldVersion);
                    }
                    else Unregister();
                    throw;
                }
                return !installed || Reclaim(retired);
            }
            finally
            {
                if (Directory.Exists(stage)) Directory.Delete(stage, true);
            }
        }
    }
}
