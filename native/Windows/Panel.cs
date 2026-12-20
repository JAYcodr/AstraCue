using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Text;
using System.Text.Json;
using System.Threading.Tasks;
using System.Windows;
using System.Windows.Controls;
using Forms = System.Windows.Forms;

namespace AstraCue;

public partial class Panel : Window
{
    record Account(string id, string label, string plan, bool off, bool supported);
    record Row(Account Data, CheckBox Box, TextBlock Result);
    readonly Dictionary<string,Row> rows = new();
    readonly Forms.NotifyIcon tray = new();
    Process? worker;
    bool loadedOnce, stopping;
    static readonly string bank = Path.Combine(AppContext.BaseDirectory,"Resources","bank");
    static bool HasBank => File.Exists(Path.Combine(bank,"shared_detector.bin")) &&
                           File.Exists(Path.Combine(bank,"unified_bank.json"));

    [STAThread]
    static int Main(string[] args)
    {
        var app = new Application();
        var panel = new Panel();
        if (args.Contains("--self-test"))
        {
            app.Startup += async (_,_) => app.Shutdown(await panel.Test());
            return app.Run();
        }
        panel.tray.Icon = System.Drawing.SystemIcons.Application;
        panel.tray.Text = "AstraCue";
        panel.tray.ContextMenuStrip = new Forms.ContextMenuStrip();
        panel.tray.ContextMenuStrip.Items.Add("显示窗口", null, (_,_) => panel.Restore());
        panel.tray.ContextMenuStrip.Items.Add("退出", null, (_,_) => panel.Close());
        panel.tray.MouseClick += (_,e) => {
            if (e.Button != Forms.MouseButtons.Left) return;
            if (panel.IsVisible) panel.Hide(); else panel.Restore();
        };
        panel.tray.Visible = true;
        return app.Run(panel);
    }

    public Panel()
    {
        InitializeComponent();
        Directory.CreateDirectory(bank);
        Status.Text = HasBank ? "等待导入" : "缺少指纹库，可先导入账号。点击右侧按钮添加文件。";
        StateChanged += (_,_) => { if (WindowState == WindowState.Minimized) Hide(); };
        Closed += (_,_) => { Stop(); tray.Dispose(); };
        UpdateControls();
    }

    void Restore() { Show(); WindowState = WindowState.Normal; Activate(); }
    IEnumerable<Account> Picks => rows.Values.Where(r => r.Box.IsChecked == true).Select(r => r.Data);

    void UpdateControls()
    {
        bool idle = worker == null;
        Rows.IsEnabled = Choices.IsEnabled = Import.IsEnabled = idle;
        Count.Text = $"已选 {Picks.Count()} / {rows.Count}";
        Run.Content = idle ? (HasBank ? "开始测试" : "打开库目录") : "停止";
        Run.IsEnabled = !stopping && (!idle || !HasBank || Picks.Any());
    }

    void Choose(object sender, RoutedEventArgs e)
    {
        var mode = (string)((Button)sender).Tag;
        foreach (var r in rows.Values)
            r.Box.IsChecked = r.Data.supported && (mode == "all" || mode == "off" && r.Data.off);
        UpdateControls();
    }

    void Mask(object? sender, RoutedEventArgs? e)
    {
        int n = 0;
        foreach (var r in rows.Values)
        {
            var a = r.Data;
            var label = Privacy.IsChecked == true ? $"账号 {++n:00}" : a.label;
            r.Box.Content = new TextBlock { Text = $"{label}   {a.plan} {(a.off ? "· 已停用" : "")}",
                TextTrimming = TextTrimming.CharacterEllipsis };
        }
    }

    void Populate(Account[] accounts)
    {
        var old = new Dictionary<string,Row>(rows);
        rows.Clear();
        Rows.Children.Clear();
        foreach (var a in accounts)
        {
            old.TryGetValue(a.id, out var previous);
            bool same = previous?.Data == a;
            var box = new CheckBox { IsEnabled = a.supported, VerticalContentAlignment = VerticalAlignment.Center,
                IsChecked = a.supported && (!loadedOnce ? !a.off : same && previous!.Box.IsChecked == true) };
            box.Click += (_,_) => UpdateControls();
            var result = new TextBlock { Text = same ? previous!.Result.Text : a.supported ? "待测试" : "未列出 Astra",
                MaxWidth = 255, TextWrapping = TextWrapping.Wrap };
            var line = new DockPanel { Margin = new Thickness(6,12,6,12) };
            DockPanel.SetDock(result,Dock.Right);
            line.Children.Add(result);
            line.Children.Add(box);
            Rows.Children.Add(line);
            rows.Add(a.id,new(a,box,result));
        }
        loadedOnce = true;
        Empty.Visibility = accounts.Length == 0 ? Visibility.Visible : Visibility.Collapsed;
        Empty.Text = "未找到 Codex 账号";
        Mask(null,null);
        UpdateControls();
    }

    async void LoadList(object sender, RoutedEventArgs e) => await Execute(new {action="list"},0);

    async void StartCheck(object sender, RoutedEventArgs e)
    {
        if (worker != null) { Stop(); return; }
        if (!HasBank)
        {
            Process.Start(new ProcessStartInfo(bank){UseShellExecute=true});
            Status.Text = "放入 unified_bank.json 和 shared_detector.bin 后返回。";
            return;
        }
        var selected = Picks.Select(a => new {a.id,a.off}).ToArray();
        if (selected.Length > 0) await Execute(new {action="check",selected},selected.Length);
    }

    protected override void OnActivated(EventArgs e)
    {
        base.OnActivated(e);
        if (Run != null)
        {
            if (HasBank && (Status.Text.StartsWith("放入") || Status.Text.StartsWith("缺少"))) Status.Text="已找到库文件，测试时将校验版本";
            UpdateControls();
        }
    }

    void Stop()
    {
        if (worker == null) return;
        stopping = true;
        UpdateControls();
        try { worker.Kill(true); } catch (InvalidOperationException) {}
    }

    static string Reason(string code) => code switch {
        "connection" => "无法连接本机 magpie，请检查网关是否启动",
        "address" => "网关地址无效", "changed" => "账号状态已变化，请刷新",
        "bank" => "指纹库缺失或版本不符", "timeout" => "请求超时",
        "inventory" => "账号清单无效", "incomplete" => "回答不完整",
        "evidence" => "证据不足", _ => code
    };

    async Task Execute(object command,int total)
    {
        using var p = new Process { StartInfo = new(Path.Combine(AppContext.BaseDirectory,"bin","astra-check.exe")) {
            UseShellExecute=false, CreateNoWindow=true, RedirectStandardInput=true, RedirectStandardOutput=true,
            StandardInputEncoding=new UTF8Encoding(false), StandardOutputEncoding=Encoding.UTF8 }};
        int hit=0, miss=0, unknown=0;
        bool ended=false;
        Row? active=null;
        Status.Text = total == 0 ? "正在读取账号…" : "正在加载指纹库…";
        Meter.Maximum = Math.Max(total,1);
        Meter.Value = 0;
        try
        {
            p.Start();
            worker=p;
            UpdateControls();
            await p.StandardInput.WriteAsync(JsonSerializer.Serialize(command));
            p.StandardInput.Close();
            while (await p.StandardOutput.ReadLineAsync() is string line && !stopping)
            {
                using var doc = JsonDocument.Parse(line);
                var ev = doc.RootElement;
                string Read(string key) => ev.TryGetProperty(key,out var v) ? v.ToString() : "";
                var kind = Read("kind");
                if (kind == "end") { ended=true; break; }
                if (kind == "error") { Status.Text=Reason(Read("reason")); return; }
                if (kind == "accounts")
                {
                    Populate(ev.TryGetProperty("accounts",out var items) ? items.Deserialize<Account[]>()! : []);
                    Status.Text=$"已导入 {rows.Count} 个账号";
                    continue;
                }
                active=rows[Read("id")];
                if (kind == "progress")
                {
                    active.Result.Text=$"第 {Read("question")} / 3 题";
                    Status.Text=$"正在测试第 {Meter.Value+1} / {total} 个账号";
                    continue;
                }
                string verdict;
                if (kind=="match") { hit++; verdict="匹配"; }
                else if (kind=="mismatch") { miss++; verdict="不匹配 · "+Read("prediction"); }
                else { unknown++; verdict="待确认 · "+Reason(Read("reason")); }
                active.Result.Text=$"{verdict}   {DateTime.Now:HH:mm}";
                active=null;
                Meter.Value++;
            }
            await p.WaitForExitAsync();
            if (!ended || p.ExitCode!=0 || total!=hit+miss+unknown) Status.Text="检测程序提前退出";
            else if (total>0) Status.Text=$"匹配 {hit}   不匹配 {miss}   待确认 {unknown}";
        }
        catch (Exception ex) { Status.Text="检测程序异常 · "+ex.GetType().Name; }
        finally
        {
            if (worker != null && !p.HasExited) p.Kill(true);
            if (active!=null) active.Result.Text="已中断";
            if (stopping) Status.Text="已停止，已发送的请求仍可能计费";
            worker=null;
            stopping=false;
            UpdateControls();
        }
    }

    async Task<int> Test()
    {
        var a=new Account("a","demo","Plus",false,true);
        Populate([a,a with {id="b",off=true},a with {id="c",supported=false}]);
        if (Picks.Single()!=a) return 1;
        Privacy.IsChecked=true;
        Mask(null,null);
        if (((TextBlock)rows["a"].Box.Content).Text.Contains("demo")) return 2;
        Choose(new Button {Tag="off"},new RoutedEventArgs());
        if (Picks.Single().id!="b") return 3;
        Populate([a,a with {id="b"}]);
        if (Picks.Any()) return 4;

        using var server = new System.Net.Sockets.TcpListener(System.Net.IPAddress.Loopback,0);
        server.Start();
        var home = Directory.CreateTempSubdirectory("AstraCue");
        try
        {
            var config = Directory.CreateDirectory(Path.Combine(home.FullName,".config","magpie"));
            File.WriteAllText(Path.Combine(config.FullName,"gateway.json"),
                JsonSerializer.Serialize(new {addr=server.LocalEndpoint.ToString()}));
            Environment.SetEnvironmentVariable("USERPROFILE",home.FullName);
            loadedOnce=false;
            var load=Execute(new {action="list"},0);
            using var timeout = new System.Threading.CancellationTokenSource(10000);
            using var client = await server.AcceptTcpClientAsync(timeout.Token);
            var stream = client.GetStream();
            using var reader = new StreamReader(stream);
            if (await reader.ReadLineAsync(timeout.Token) != "GET /v1/magpie/accounts?provider=codex&models=1 HTTP/1.1") return 5;
            while (await reader.ReadLineAsync(timeout.Token) is {Length:>0}) {}
            var body = """{"data":[{"provider":"codex","kind":"account","id":"test","pin":"codex/test","label":"测试","on":true,"models":["gpt-6.3-astra"]}]}""";
            await stream.WriteAsync(Encoding.UTF8.GetBytes($"HTTP/1.1 200 OK\r\nContent-Length: {Encoding.UTF8.GetByteCount(body)}\r\nConnection: close\r\n\r\n{body}"));
            await load;
            return Picks.Single().label=="测试" && Status.Text=="已导入 1 个账号" ? 0 : 6;
        }
        finally { home.Delete(true); }
    }
}
