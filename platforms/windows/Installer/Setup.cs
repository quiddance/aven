using System;
using System.Diagnostics;
using System.IO;
using System.Threading;
using System.Threading.Tasks;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Markup;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using System.Windows.Threading;

[assembly: System.Runtime.Versioning.TargetFramework(".NETFramework,Version=v4.8")]
[assembly: System.Reflection.AssemblyTitle("Aven Setup")]
[assembly: System.Reflection.AssemblyCompany("Quiddance")]

namespace Aven.Setup
{
    internal sealed class Setup
    {
        enum Page { Start, Installing, Warning, Finishing, Done, Failed }
#if AVEN_ARM64
        const string Architecture = "ARM64";
#else
        const string Architecture = "x64";
#endif
        readonly Window window;
        readonly Button primary, secondary, terms;
        readonly bool removing;
        Page current;
        bool closing;
        CancellationTokenSource cancellation;
        Payload payload;
        T Get<T>(string name) where T : class => (T)window.FindName(name);

        Setup(bool remove)
        {
            removing = remove;
            using (var xaml = Package.Resource("View")) window = (Window)XamlReader.Load(xaml);
            window.Title = Package.Product + " Setup";
            primary = Get<Button>("Primary");
            secondary = Get<Button>("Secondary");
            terms = Get<Button>("Terms");
            var logo = new BitmapImage();
            using (var png = Package.Resource("Logo"))
            {
                logo.BeginInit();
                logo.CacheOption = BitmapCacheOption.OnLoad;
                logo.StreamSource = png;
                logo.EndInit();
            }
            Get<Image>("Logo").Source = logo;
            primary.Click += (s, e) => Accept();
            secondary.Click += (s, e) => Cancel();
            terms.Click += (s, e) => ShowTerms(true);
            Get<Button>("Back").Click += (s, e) => ShowTerms(false);
            window.MouseLeftButtonDown += (s, e) => { if (!e.Handled && !Get<Grid>("License").IsVisible) window.DragMove(); };
            window.PreviewKeyDown += (s, e) => {
                if (e.Key == Key.Escape) { e.Handled = true; Cancel(); }
            };
            window.Closing += (s, e) => {
                if (closing) return;
                e.Cancel = true;
                window.Dispatcher.BeginInvoke(new Action(Cancel));
            };
            window.Loaded += (s, e) => Start();
            window.Activated += (s, e) => {
                if (current == Page.Start && !window.IsKeyboardFocusWithin && !Get<Grid>("License").IsVisible)
                    (removing ? secondary : primary).Focus();
            };
        }

        void Start()
        {
            bool installed = Directory.Exists(Installation.App);
            if (removing)
                Show(Page.Start, "Remove " + Package.Product + "?", "Your profile and browsing data will stay on this PC.", "Uninstall");
            else
                Show(Page.Start, Package.Product, "Windows " + Architecture + "  ·  " + Package.Version + "\n" +
                    (installed ? "Your profile will be kept." : "Install for this Windows account."),
                    installed ? "Agree and update" : "Agree and install");
            terms.Visibility = removing ? Visibility.Collapsed : Visibility.Visible;
        }

        void ShowTerms(bool visible)
        {
            Get<Grid>("Face").Visibility = visible ? Visibility.Collapsed : Visibility.Visible;
            Get<Grid>("License").Visibility = visible ? Visibility.Visible : Visibility.Collapsed;
            if (visible)
            {
                var text = Get<TextBox>("Agreement");
                text.Text = string.Join(Environment.NewLine, Package.Lines("Terms"));
                text.ScrollToHome();
                text.Focus();
            }
            else terms.Focus();
        }

        void Show(Page next, string heading, string detail, string action, string other = "Cancel")
        {
            current = next;
            bool working = next == Page.Installing || next == Page.Finishing;
            Get<FrameworkElement>("Artwork").Margin = new Thickness(0, working ? 69 : 31, 0, 0);
            Get<StackPanel>("Meter").Visibility = working ? Visibility.Visible : Visibility.Collapsed;
            Get<StackPanel>("Copy").Visibility = working ? Visibility.Collapsed : Visibility.Visible;
            Get<TextBlock>("Heading").Text = heading;
            Get<TextBlock>("Detail").Text = detail;
            terms.Visibility = Visibility.Collapsed;
            primary.Content = action;
            primary.Visibility = action == null ? Visibility.Collapsed : Visibility.Visible;
            secondary.Content = other;
            secondary.Visibility = other == null ? Visibility.Collapsed : Visibility.Visible;
            primary.Margin = new Thickness(other == null ? 0 : 12, 0, 0, 0);
            primary.Background = new SolidColorBrush(next == Page.Warning || removing ?
                Color.FromRgb(178, 47, 56) : Color.FromRgb(22, 77, 228));
            if (working || next == Page.Warning || (removing && next == Page.Start)) secondary.Focus();
            else primary.Focus();
        }

        void Progress(int value, string status)
        {
            Get<ProgressBar>("Progress").Value = value;
            Get<TextBlock>("Percent").Text = value + "%";
            Get<TextBlock>("Status").Text = status;
        }

        void Exit()
        {
            closing = true;
            window.Close();
        }

        void Cancel()
        {
            if (Get<Grid>("License").IsVisible) { ShowTerms(false); return; }
            switch (current)
            {
                case Page.Installing:
                    payload.Ready.Reset();
                    Show(Page.Warning, "Cancel installation?", "Setup will discard the unfinished installation.\nYour current browser and profile will stay intact.",
                        "Stop installation", "Keep installing");
                    break;
                case Page.Warning:
                    Show(Page.Installing, "", "", null, "Cancel installation");
                    payload.Ready.Set();
                    break;
                case Page.Finishing: break;
                default: Exit(); break;
            }
        }

        void Accept()
        {
            switch (current)
            {
                case Page.Start:
                case Page.Failed: Run(); break;
                case Page.Warning:
                    Show(Page.Finishing, "", "", null, null);
                    Progress(0, "Cancelling…");
                    cancellation.Cancel();
                    payload.Ready.Set();
                    break;
                case Page.Done:
                    if (!removing)
                    {
                        try { Process.Start(new ProcessStartInfo(Installation.Exe) { WorkingDirectory = Installation.App }); }
                        catch (System.ComponentModel.Win32Exception)
                        {
                            Show(Page.Done, "Couldn’t open " + Package.ShortName, "Try opening " + Package.Product + " from Start.", null, "Close");
                            return;
                        }
                    }
                    Exit();
                    break;
            }
        }

        async void Run()
        {
            Show(removing ? Page.Finishing : Page.Installing, "", "", null, removing ? null : "Cancel installation");
            Progress(0, removing ? "Removing " + Package.ShortName : "Preparing installation");
            cancellation = new CancellationTokenSource();
            int previous = -1;
            payload = new Payload(cancellation.Token, (n, text) => {
                if (n == previous) return;
                previous = n;
                window.Dispatcher.Invoke(() => Progress(n, text));
            });
            try
            {
                bool cleaned = await Task.Run(() => Installation.Apply(payload, removing, () => {
                    // Resolve a pending warning before swapping anything. Cancellation
                    // and entry to the short commit phase are serialized on the UI thread.
                    while (true)
                    {
                        payload.Check();
                        if (window.Dispatcher.Invoke(() => {
                            cancellation.Token.ThrowIfCancellationRequested();
                            if (current == Page.Warning) return false;
                            Show(Page.Finishing, "", "", null, null);
                            Progress(98, removing ? "Removing " + Package.ShortName : "Finishing installation");
                            return true;
                        })) return;
                    }
                }));
                const string deferred = "Windows is using some old files. Setup will retry cleanup next time.";
                if (removing) Show(Page.Done, Package.ShortName + " removed", cleaned ? "Your browsing data is still on this PC." : deferred, "Done", null);
                else Show(Page.Done, Package.ShortName + " is ready", cleaned ? Package.Product + "  ·  " + Package.Version : deferred, "Open " + Package.ShortName, "Close");
            }
            catch (Exception ex)
            {
                if (cancellation.IsCancellationRequested) { Exit(); return; }
                var text = ex is InvalidDataException ? ex.Message :
                    "Check disk space and folder permissions, then try again.";
                Show(Page.Failed, "Setup couldn’t finish", text, "Try again", "Close");
            }
            finally
            {
                payload.Ready.Dispose();
                cancellation.Dispose();
            }
        }

        [STAThread]
        static int Main(string[] args)
        {
            if ((args.Length == 0 || (args.Length == 1 && args[0] == "--uninstall")) &&
                string.Equals(Package.Self, Installation.Uninstaller, StringComparison.OrdinalIgnoreCase))
            {
                // Run the UI outside the app tree so Windows can release the installed files.
                string copy = Path.Combine(Path.GetTempPath(), "Aven-Remove-" + Guid.NewGuid().ToString("N") + ".exe");
                File.Copy(Package.Self, copy);
                Process.Start(copy, "--confirm-removal");
                return 0;
            }
            bool remove = args.Length == 1 && args[0] == "--confirm-removal";
            if (!remove && args.Length != 0) return 2;
            using (var instance = new Mutex(true, @"Local\" + Package.Identity + ".Setup", out bool owner))
            {
                if (!owner) return 2;
                var app = new Application();
                var view = new Setup(remove);
                return app.Run(view.window);
            }
        }
    }
}
