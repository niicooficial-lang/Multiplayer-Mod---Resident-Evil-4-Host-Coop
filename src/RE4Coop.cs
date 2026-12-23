using System;
using System.IO;
using System.Net;
using System.Net.Sockets;
using System.Reflection;
using System.Text.RegularExpressions;
using System.Threading;
using System.Collections.Generic;

class RE4Coop
{
    const int Porta = 27400;
    // v74: relogio do Windows em 1 ms (sem isso o Sleep do laco dormia ~15 ms e o pacote saia ate 15 ms atrasado)
    [System.Runtime.InteropServices.DllImport("winmm.dll")] static extern uint timeBeginPeriod(uint ms);
    const string Pasta = "RESIDENT EVIL 4  BIOHAZARD RE4";

    // v71: idioma escolhido no menu do jogo (coop/menu.json, campo idioma). Sem menu.json = instalacao nova = ingles.
    static bool En = true;
    static string T(string pt, string en) { return En ? en : pt; }

    // correcao auditoria: erro visivel no console, no maximo 1 a cada `intervalo` ms (antes catch vazio)
    static int ultLogErro;
    static void LogErro(string onde, string msg, int intervalo = 5000)
    {
        int ag = Environment.TickCount;
        if (ag - ultLogErro < intervalo) return;
        ultLogErro = ag;
        Console.WriteLine("[erro] " + onde + ": " + msg);
    }

    static void LerIdioma(string jogo)
    {
        try
        {
            string p = Path.Combine(jogo, @"reframework\data\coop\menu.json");
            if (!File.Exists(p)) { En = true; return; }
            string j = System.Text.Encoding.UTF8.GetString(LerSemTrancar(p));
            if (j.Trim().Length == 0) return;
            En = Regex.IsMatch(j, "\"idioma\"\\s*:\\s*\"en\"");
        }
        catch { }
    }

    static void Main(string[] args)
    {
        Console.Title = "RE4 Coop";
        Console.WriteLine("=== RE4 Coop (v80: chefes sincronizados, reset automatico ao carregar save / synced bosses, automatic reset on save load) ===\n");
        try
        {
            string jogo = AcharJogo();
            if (jogo == null)
            {
                Console.WriteLine("RE4 not found. Paste the game folder path (where re4.exe is):\nNao achei o RE4. Cole o caminho da pasta do jogo (onde fica o re4.exe):");
                jogo = (Console.ReadLine() ?? "").Trim().Trim('"');
                if (!File.Exists(Path.Combine(jogo, "re4.exe"))) { Fim("re4.exe not found in that folder. / re4.exe nao encontrado nessa pasta."); return; }
            }
            LerIdioma(jogo);
            Instalar(jogo);

            // v34: a conexao agora e escolhida no menu dentro do jogo (Hospedar / Entrar).
            // Ainda aceita o IP na linha de comando, como antes.
            string ip = args.Length > 0 ? args[0] : null;
            Ponte(jogo, ip);
        }
        catch (Exception e) { Fim(T("Erro: ", "Error: ") + e.Message); }
    }

    static void Fim(string msg)
    {
        Console.WriteLine("\n" + msg + "\n" + T("Aperte Enter para sair.", "Press Enter to exit."));
        Console.ReadLine();
    }

    static string AcharJogo()
    {
        var libs = new List<string>();
        foreach (string steam in new[] {
            @"C:\Program Files (x86)\Steam", @"C:\Program Files\Steam" })
        {
            string vdf = Path.Combine(steam, @"steamapps\libraryfolders.vdf");
            if (!File.Exists(vdf)) continue;
            libs.Add(steam);
            foreach (Match m in Regex.Matches(File.ReadAllText(vdf), "\"path\"\\s+\"([^\"]+)\""))
                libs.Add(m.Groups[1].Value.Replace(@"\\", @"\"));
        }
        foreach (DriveInfo d in DriveInfo.GetDrives())
            if (d.DriveType == DriveType.Fixed) libs.Add(Path.Combine(d.Name, "SteamLibrary"));
        foreach (string lib in libs)
        {
            string p = Path.Combine(lib, @"steamapps\common\" + Pasta);
            if (File.Exists(Path.Combine(p, "re4.exe"))) return p;
        }
        return null;
    }

    static byte[] Recurso(string nome)
    {
        using (Stream s = Assembly.GetExecutingAssembly().GetManifestResourceStream(nome))
        using (var ms = new MemoryStream()) { s.CopyTo(ms); return ms.ToArray(); }
    }

    static void Instalar(string jogo)
    {
        string dll = Path.Combine(jogo, "dinput8.dll");
        if (File.Exists(dll) && new FileInfo(dll).Length > 0)
            Console.WriteLine(T("REFramework ja instalado.", "REFramework already installed."));
        else
        {
            File.WriteAllBytes(dll, Recurso("dinput8.dll"));
            Console.WriteLine(T("REFramework instalado.", "REFramework installed."));
        }
        string auto = Path.Combine(jogo, @"reframework\autorun");
        Directory.CreateDirectory(auto);
        // o mod Multiplayer RE4R briga com este: se estiver instalado, guarda num backup
        string plug = Path.Combine(jogo, @"reframework\plugins\Re4-Co-op.dll");
        if (File.Exists(plug))
        {
            string bk = Path.Combine(jogo, @"reframework\backup_multiplayer_re4r");
            Directory.CreateDirectory(bk);
            foreach (string f in new[] { "data.lua", "logic.lua", "module.lua", "runtime.lua", "shared.lua", "sub 1.lua", "system.lua" })
            {
                string p = Path.Combine(auto, f);
                if (!File.Exists(p)) continue;
                string d = Path.Combine(bk, f);
                if (File.Exists(d)) File.Delete(d);
                File.Move(p, d);
            }
            string dp = Path.Combine(bk, "Re4-Co-op.dll");
            if (File.Exists(dp)) File.Delete(dp);
            File.Move(plug, dp);
            Console.WriteLine(T("Mod Multiplayer RE4R guardado em reframework\\backup_multiplayer_re4r (para voltar, mova os arquivos de volta).", "Multiplayer RE4R mod moved to reframework\\backup_multiplayer_re4r (to undo, move the files back)."));
        }
        // v74: sobras da versao de 4 a 8 jogadores (RE4Coop-Multi). Paradas aqui, mas rodando a toa todo quadro.
        // O RE4Coop-Multi poe de novo quando for aberto.
        // correcao auditoria: avisa qual arquivo nao foi apagado (travado por jogo/antivirus = scripts obsoletos continuam)
        try
        {
            foreach (string f in Directory.GetFiles(auto, "coop_clone_j*.lua"))
                try { File.Delete(f); } catch (Exception e) { Console.WriteLine(T("Aviso: nao apaguei ", "Warning: could not delete ") + f + ": " + e.Message); }
        }
        catch (Exception e) { LogErro("limpeza clone_j", e.Message); }
        File.WriteAllBytes(Path.Combine(auto, "posicao.lua"), Recurso("posicao.lua"));
        File.WriteAllBytes(Path.Combine(auto, "coop_clone3.lua"), Recurso("coop_clone3.lua"));
        File.WriteAllBytes(Path.Combine(auto, "coop_inimigos.lua"), Recurso("coop_inimigos.lua"));
        File.WriteAllBytes(Path.Combine(auto, "coop_spawns.lua"), Recurso("coop_spawns.lua"));
        File.WriteAllBytes(Path.Combine(auto, "coop_flags.lua"), Recurso("coop_flags.lua"));
        File.WriteAllBytes(Path.Combine(auto, "coop_menu.lua"), Recurso("coop_menu.lua"));
        File.WriteAllBytes(Path.Combine(auto, "coop_itens.lua"), Recurso("coop_itens.lua"));
        File.WriteAllBytes(Path.Combine(auto, "coop_portas.lua"), Recurso("coop_portas.lua"));
        // v54: sons do parceiro e granadas
        File.WriteAllBytes(Path.Combine(auto, "coop_som.lua"), Recurso("coop_som.lua"));
        File.WriteAllBytes(Path.Combine(auto, "coop_granadas.lua"), Recurso("coop_granadas.lua"));
        // v56: nome em cima do parceiro (placa) e as fontes dela; sem as fontes fica com a fonte padrao
        File.WriteAllBytes(Path.Combine(auto, "coop_placa.lua"), Recurso("coop_placa.lua"));
        // v58: puxar o parceiro travado (F5)
        File.WriteAllBytes(Path.Combine(auto, "coop_puxar.lua"), Recurso("coop_puxar.lua"));
        // v59: armadilhas de urso e bombas de laser iguais nos dois jogos
        File.WriteAllBytes(Path.Combine(auto, "coop_armadilhas.lua"), Recurso("coop_armadilhas.lua"));
        File.WriteAllBytes(Path.Combine(auto, "coop_animais.lua"), Recurso("coop_animais.lua"));
        // v63: troca de personagem no meio do jogo
        File.WriteAllBytes(Path.Combine(auto, "coop_troca.lua"), Recurso("coop_troca.lua"));
        // v68: voo para sair do limbo (so funciona no host)
        File.WriteAllBytes(Path.Combine(auto, "coop_voo.lua"), Recurso("coop_voo.lua"));
        try
        {
            string fontes = Path.Combine(jogo, @"reframework\fonts");
            Directory.CreateDirectory(fontes);
            string win = Environment.GetFolderPath(Environment.SpecialFolder.Fonts);
            foreach (var par in new[] { new[] { "segoeuib.ttf", "coop_placa_b.ttf" }, new[] { "seguisb.ttf", "coop_placa_sb.ttf" } })
            {
                string de = Path.Combine(win, par[0]), para = Path.Combine(fontes, par[1]);
                if (File.Exists(de) && !File.Exists(para)) File.Copy(de, para);
            }
        }
        catch (Exception e) { Console.WriteLine(T("Fontes da placa nao copiadas (fica com a fonte padrao): ", "Name tag fonts not copied (using the default font): ") + e.Message); }
        Directory.CreateDirectory(Path.Combine(jogo, @"reframework\data\coop"));
        Console.WriteLine(T("Script do co-op instalado.", "Co-op scripts installed."));
    }

    // IPs deste PC; o do Radmin (comeca com 26.) vem primeiro
    static string MeusIps()
    {
        var radmin = new List<string>();
        var outros = new List<string>();
        try
        {
            foreach (var ni in System.Net.NetworkInformation.NetworkInterface.GetAllNetworkInterfaces())
            {
                if (ni.OperationalStatus != System.Net.NetworkInformation.OperationalStatus.Up) continue;
                foreach (var ua in ni.GetIPProperties().UnicastAddresses)
                {
                    if (ua.Address.AddressFamily != AddressFamily.InterNetwork) continue;
                    string s = ua.Address.ToString();
                    if (s.StartsWith("127.")) continue;
                    if (s.StartsWith("26.")) radmin.Add(s); else outros.Add(s);
                }
            }
        }
        catch { }
        radmin.AddRange(outros);
        return string.Join(", ", radmin.ToArray());
    }

    // v57: JSON sem espacos fora das aspas (o texto dentro das aspas fica igual)
    static byte[] Compacto(byte[] a)
    {
        var o = new byte[a.Length];
        int n = 0;
        bool aspas = false, escape = false;
        foreach (byte x in a)
        {
            if (aspas)
            {
                o[n++] = x;
                if (escape) escape = false;
                else if (x == (byte)'\\') escape = true;
                else if (x == (byte)'"') aspas = false;
            }
            else
            {
                if (x == (byte)' ' || x == (byte)'\t' || x == (byte)'\r' || x == (byte)'\n') continue;
                if (x == (byte)'"') aspas = true;
                o[n++] = x;
            }
        }
        var r = new byte[n];
        Array.Copy(o, r, n);
        return r;
    }

    // v65: le o arquivo deixando o jogo gravar ao mesmo tempo (File.ReadAllBytes impedia o jogo de abrir para gravar)
    static byte[] LerSemTrancar(string p)
    {
        using (var fs = new FileStream(p, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete))
        {
            var buf = new byte[fs.Length];
            int n = 0;
            while (n < buf.Length) { int r = fs.Read(buf, n, buf.Length - n); if (r <= 0) break; n += r; }
            if (n != buf.Length) Array.Resize(ref buf, n);
            return buf;
        }
    }

    static bool Igual(byte[] a, byte[] b)
    {
        if (a.Length != b.Length) return false;
        for (int i = 0; i < a.Length; i++) if (a[i] != b[i]) return false;
        return true;
    }

    static void Ponte(string jogo, string ip)
    {
        string data = Path.Combine(jogo, @"reframework\data\coop");
        string local = Path.Combine(data, "local.json");
        string remote = Path.Combine(data, "remote.json");

        string pingArq = Path.Combine(data, "ping.json");
        try { timeBeginPeriod(1); } catch (Exception e) { LogErro("timeBeginPeriod", e.Message); }
        var udp = new UdpClient(Porta);
        try { udp.Client.IOControl(-1744830452, new byte[] { 0 }, null); } catch (Exception e) { LogErro("IOControl(UDP_CONNRESET)", e.Message); }
        string conexao = Path.Combine(data, "conexao.json");
        string statusArq = Path.Combine(data, "status.json");
        string modo = "parado";
        string pedidoAntes = "";
        try { File.Delete(conexao); } catch (Exception e) { LogErro("conexao.json", e.Message); } // stale request replay se falhar
        long env = 0, volta = 0, recAntes = 0, statusT = 0;
        Receptor.Iniciar(udp, null, remote);
        if (ip != null) { Receptor.destino = new IPEndPoint(IPAddress.Parse(ip), Porta); modo = "entrar"; }

        string meusIps = MeusIps();
        Console.WriteLine(T("\nPonte ligada na porta UDP ", "\nBridge running on UDP port ") + Porta + T(". Seus IPs: ", ". Your IPs: ") + meusIps);
        Console.WriteLine(T("No jogo, aperte F10 para abrir o menu do co-op (Hospedar ou Entrar).", "In the game, press F10 to open the co-op menu (Host or Join)."));
        Console.WriteLine(T("Deixe esta janela aberta enquanto joga. Feche para parar.\n", "Keep this window open while you play. Close it to stop.\n"));
        // v53: o laco roda por tempo (antes contava voltas de 25 ms) e manda o pacote assim que o jogo grava um novo
        var relogioPonte = System.Diagnostics.Stopwatch.StartNew();
        long ultStatus = -100000, ultPing = -100000, ultConsole = 0, ultEnvio = -100000;
        byte[] ultimoEnviado = null;
        long marcaLocal = 0;
        while (true)
        {
            long agora = relogioPonte.ElapsedMilliseconds;
            // pedido do menu do jogo: {"modo":"hospedar"} ou {"modo":"entrar","ip":"26.x.x.x"} ou {"modo":"parar"}
            if (agora - ultStatus >= 500)
            {
                ultStatus = agora;
                try
                {
                    string p = File.Exists(conexao) ? File.ReadAllText(conexao) : "";
                    if (p != pedidoAntes && p.Length > 0)
                    {
                        pedidoAntes = p;
                        Match mm = Regex.Match(p, "\"modo\"\\s*:\\s*\"(\\w+)\"");
                        Match mi = Regex.Match(p, "\"ip\"\\s*:\\s*\"([0-9.]+)\"");
                        string novo = mm.Success ? mm.Groups[1].Value : "";
                        if (novo == "hospedar") { Receptor.Hospedando = true; Receptor.destino = null; modo = "hospedar"; Console.WriteLine(T("Hospedando: esperando o parceiro entrar.", "Hosting: waiting for your partner to join.")); }
                        else if (novo == "entrar" && mi.Success)
                        {
                            IPAddress a;
                            if (IPAddress.TryParse(mi.Groups[1].Value, out a))
                            {
                                Receptor.Hospedando = false; Receptor.destino = new IPEndPoint(a, Porta); modo = "entrar";
                                Console.WriteLine(T("Entrando no jogo de ", "Joining the game at ") + a);
                            }
                            else LogErro("conexao", T("IP invalido: ", "invalid IP: ") + mi.Groups[1].Value);
                        }
                        else if (novo == "parar") { Receptor.Hospedando = false; Receptor.destino = null; modo = "parado"; Console.WriteLine(T("Desconectado.", "Disconnected.")); }
                        // correcao auditoria: pedido que nao e hospedar/entrar/parar era ignorado sem aviso
                        else LogErro("conexao", T("pedido nao reconhecido: ", "unknown request: ") + (novo.Length > 0 ? novo : p));
                    }
                    // botao "Copiar" do menu: copia o IP para a area de transferencia do Windows
                    string copiarArq = Path.Combine(data, "copiar.json");
                    if (File.Exists(copiarArq))
                    {
                        string cj = File.ReadAllText(copiarArq);
                        File.Delete(copiarArq);
                        Match mc = Regex.Match(cj, "\"ip\"\\s*:\\s*\"([0-9.]+)\"");
                        if (mc.Success)
                        {
                            string txt = mc.Groups[1].Value;
                            bool copiado = false;
                            var th = new Thread(() => { try { System.Windows.Forms.Clipboard.SetText(txt); copiado = true; } catch (Exception e) { LogErro("clipboard", e.Message); } });
                            th.SetApartmentState(ApartmentState.STA);
                            th.IsBackground = true;
                            th.Start();
                            th.Join(300); // correcao auditoria: era 1000 ms travando o laco da ponte
                            // correcao auditoria: avisa so o resultado de verdade (antes imprimia "copiado" sempre)
                            if (copiado) Console.WriteLine(T("IP copiado: ", "IP copied: ") + txt);
                            else LogErro("clipboard", T("nao consegui copiar o IP (300 ms) - copie manualmente: ", "could not copy IP (300 ms) - copy manually: ") + txt);
                        }
                    }
                    var d = Receptor.destino;
                    // v80: inteiro de uma vez (os chefes leem quem hospeda daqui)
                    // correcao auditoria: campo "t" (contador que muda a cada gravacao) - o menu do jogo
                    // usa para detectar que o exe parou (arquivo parado de mudar = exe morto)
                    statusT++;
                    string statusJson = "{\"modo\":\"" + modo + "\",\"t\":" + statusT
                        + ",\"parceiro\":\"" + (d != null ? d.Address.ToString() : "")
                        + "\",\"meus_ips\":\"" + meusIps + "\"}";
                    if (!Receptor.GravarInteiro(statusArq, System.Text.Encoding.UTF8.GetBytes(statusJson)))
                        LogErro("status.json", T("nao consegui gravar (o jogo pode ver estado velho)", "write failed (game may see stale state)"));
                }
                catch (Exception e) { LogErro("conexao/menu", e.Message); }
            }
            try
            {
                var d = Receptor.destino;
                if (d != null)
                {
                    // v65: so abre o local.json quando o jogo gravou de novo (antes abria uns 250 vezes por segundo e
                    // disputava o arquivo com o jogo, que ficava esperando 20 a 60 ms para gravar), e abre sem trancar
                    var fi = new FileInfo(local);
                    long marca = fi.Exists ? (fi.LastWriteTimeUtc.Ticks ^ fi.Length) : 0;
                    byte[] b = null;
                    if (marca != marcaLocal || agora - ultEnvio >= 100)
                    {
                        b = LerSemTrancar(local);
                        marcaLocal = marca;
                        // pela metade (o jogo ainda gravando): tenta de novo na proxima volta
                        if (b.Length <= 12 || b[b.Length - 1] != (byte)'}') { marcaLocal = 0; b = null; }
                    }
                    // v53: manda so quando o pacote mudou (o jogo grava uns 30 por segundo), e repete a cada 100 ms mesmo parado
                    if (b != null && (ultimoEnviado == null || agora - ultEnvio >= 100 || !Igual(b, ultimoEnviado)))
                    {
                        // v57: tira os espacos e quebras de linha do JSON antes de mandar (o arquivo vem com recuo e
                        // 60% dele era espaco). O pacote cai de ~14 KB para ~6 KB e para de encher a internet de quem envia.
                        byte[] c = Compacto(b);
                        udp.Send(c, c.Length, d);
                        env++;
                        ultimoEnviado = b;
                        ultEnvio = agora;
                    }
                }
            }
            // correcao auditoria: falha de envio visivel (30 s de intervalo: enquanto o jogo nao abre, o local.json nao existe)
            catch (Exception e) { LogErro("envio", e.Message, 30000); }
            volta++;
            if (agora - ultPing >= 250)
            {
                ultPing = agora;
                Receptor.MandarPing();
                // v79: inteiro de uma vez (o jogo as vezes lia o ping.json vazio)
                try
                {
                    if (!Receptor.GravarInteiro(pingArq, System.Text.Encoding.ASCII.GetBytes(Receptor.Json())))
                        LogErro("ping.json", T("nao consegui gravar", "write failed"));
                }
                catch (Exception e) { LogErro("ping.json", e.Message); }
            }
            if (agora - ultConsole >= 5000)
            {
                ultConsole = agora;
                long rec = Receptor.Rec;
                Console.WriteLine(T("enviados: ", "sent: ") + env + T("  recebidos: ", "  received: ") + rec + "  (" + (rec - recAntes) / 5 + "/s)  ping: " + Receptor.PingTexto());
                // correcao auditoria: visibilidade - pacotes de terceiros descartados e falhas de gravacao
                if (Receptor.Ignorados > 0)
                    Console.WriteLine(T("  pacotes de terceiros descartados: ", "  third-party packets dropped: ") + Receptor.Ignorados + T(" (ultimo de ", " (last from ") + Receptor.IgnoradosDe + ")");
                if (Receptor.GravFalhas > 0)
                    Console.WriteLine(T("  falhas ao gravar pacote no disco: ", "  packet write failures: ") + Receptor.GravFalhas);
                recAntes = rec;
            }
            Thread.Sleep(1); // v74: era 4 (que na pratica virava ~15 ms)
        }
    }
}
