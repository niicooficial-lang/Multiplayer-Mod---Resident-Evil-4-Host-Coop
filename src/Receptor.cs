using System;
using System.Diagnostics;
using System.IO;
using System.Net;
using System.Net.Sockets;
using System.Threading;

// Recebe numa thread propria e mede o ping (ida e volta) com pacotes PING/PONG.
// v57: o arquivo remote.json e gravado por outra thread. Antes a gravacao era feita na mesma thread que
// responde o PING; quando o disco (ou o antivirus olhando o arquivo) demorava, os pacotes faziam fila,
// a resposta atrasava e o ping pulava para 100 ms ou mais. Agora quem recebe nunca espera o disco:
// so guarda o ultimo pacote, e o gravador grava sempre o mais novo (os velhos da fila sao pulados).
static class Receptor
{
    static UdpClient udp;
    // correcao auditoria: volatile - destino/Hospedando sao escritos pelas duas threads (ponte e receptora)
    public static volatile IPEndPoint destino;   // null = ainda sem parceiro (hospedando, esperando)
    public static volatile bool Hospedando;      // hospedar: o parceiro e quem mandar pacote primeiro
    public static long Ignorados;                // pacotes de terceiros descartados
    public static string IgnoradosDe = "";       // endereco do ultimo terceiro descartado
    static long ultimoParceiro;                  // ultima vez que o parceiro fixado mandou QUALQUER coisa
    static long[] pingT0s = new long[8];         // eco do NOSSO relogio dos ultimos PINGs enviados
    static int pingT0i;
    static int ultLogRede;
    static string remote;
    static readonly Stopwatch relogio = Stopwatch.StartNew();
    static double ping = -1, pingMedio = -1;
    static long ultimoRec = -1;
    public static long Rec;
    public static long PingPicos;       // v57: quantos pings passaram de 80 ms (mostrado na janela)
    public static double PingMaior = -1;

    static byte[] pendente;             // ultimo pacote do parceiro ainda nao gravado
    static readonly object trava = new object();
    static readonly AutoResetEvent chegou = new AutoResetEvent(false);

    public static void Iniciar(UdpClient u, IPEndPoint d, string arqRemoto)
    {
        udp = u; destino = d; remote = arqRemoto;
        try { udp.Client.ReceiveBufferSize = 1 << 20; } catch { }
        var t = new Thread(Laco);
        t.IsBackground = true;
        t.Priority = ThreadPriority.AboveNormal;
        t.Start();
        var g = new Thread(Gravador);
        g.IsBackground = true;
        g.Start();
    }

    static bool Comeca(byte[] p, string s)
    {
        if (p.Length < 12) return false;
        for (int i = 0; i < 4; i++) if (p[i] != s[i]) return false;
        return true;
    }

    // correcao auditoria: erro de rede visivel, no maximo 1 a cada 5 s (antes o catch engolia tudo)
    public static void LogRede(string onde, string msg)
    {
        int ag = Environment.TickCount;
        if (ag - ultLogRede < 5000) return;
        ultLogRede = ag;
        Console.WriteLine("[rede] " + onde + ": " + msg);
    }

    static void Laco()
    {
        var de = new IPEndPoint(IPAddress.Any, 0);
        while (true)
        {
            try
            {
                byte[] p = udp.Receive(ref de);
                // correcao auditoria: so aceita pacotes do parceiro. No host adota um endpoint (que
                // precisa ser JSON de dados, nao PING de scanner) e consegue se recuperar se o parceiro
                // sumir; no join o destino ja vem configurado. Terceiro e descartado aqui, antes de
                // virar remote.json (antes qualquer um injetava estado do "parceiro" no jogo).
                bool json = p.Length > 12 && p[0] == (byte)'{';
                if (destino == null)
                {
                    if (!Hospedando || !json) continue; // so pacote de dados vira parceiro (PING/PONG de scanner nao)
                    destino = new IPEndPoint(de.Address, de.Port);
                    ultimoParceiro = relogio.ElapsedMilliseconds;
                    Ignorados = 0; IgnoradosDe = "";
                    Console.WriteLine("parceiro conectado: " + de.Address);
                }
                else if (!destino.Address.Equals(de.Address))
                {
                    // so o ENDERECO importa (nao a porta): NAT pode reescrever a porta de origem do
                    // parceiro. Se o parceiro fixado nao manda NADA ha mais de 3 s (morreu ou mudou de
                    // IP), um pacote de DADOS de outro endereco re-adota; senao e terceiro e cai fora.
                    long mudo = relogio.ElapsedMilliseconds - ultimoParceiro;
                    if (Hospedando && json && mudo > 3000)
                    {
                        destino = new IPEndPoint(de.Address, de.Port);
                        ultimoParceiro = relogio.ElapsedMilliseconds;
                        Ignorados = 0; IgnoradosDe = "";
                        Console.WriteLine("parceiro re-adotado (o anterior sumiu ha " + mudo / 1000 + " s): " + de.Address);
                    }
                    else
                    {
                        Ignorados++; IgnoradosDe = de.Address.ToString();
                        continue;
                    }
                }
                else
                {
                    // mesmo endereco: registra vida e atualiza a porta (restart do exe do parceiro
                    // mudou o mapeamento; sem isso os dados iam para a porta morta, sem auto-cura)
                    ultimoParceiro = relogio.ElapsedMilliseconds;
                    if (destino.Port != de.Port) destino = new IPEndPoint(de.Address, de.Port);
                }
                if (Comeca(p, "PING"))
                {
                    p[1] = (byte)'O'; // devolve como PONG, com o mesmo tempo
                    udp.Send(p, p.Length, destino);
                }
                else if (Comeca(p, "PONG"))
                {
                    // correcao auditoria: so aceita eco de um PING que NOS mandamos (t0 gravado no nosso
                    // relogio aqui). PING/PONG forjado nao casa com nenhum t0 guardado e cai fora.
                    long eco = BitConverter.ToInt64(p, 4);
                    long t0 = 0;
                    if (eco != 0) for (int i = 0; i < 8; i++) if (pingT0s[i] == eco) { t0 = eco; break; }
                    if (t0 != 0)
                    {
                        double ms = (relogio.ElapsedTicks - t0) * 1000.0 / Stopwatch.Frequency;
                        if (ms >= 0 && ms < 5000)
                        {
                            ping = ms;
                            if (ms > 80) PingPicos++;
                            if (ms > PingMaior) PingMaior = ms;
                            pingMedio = pingMedio < 0 ? ms : pingMedio * 0.8 + ms * 0.2;
                        }
                    }
                }
                else if (p.Length > 12)
                {
                    lock (trava) pendente = p;
                    chegou.Set();
                    Rec++;
                    ultimoRec = relogio.ElapsedMilliseconds;
                }
            }
            catch (Exception e)
            {
                LogRede("receber", e.Message);
                Thread.Sleep(1);
            }
        }
    }

    // v79: troca o arquivo inteiro de uma vez (o jogo ve o pacote velho ou o novo, nunca a metade)
    [System.Runtime.InteropServices.DllImport("kernel32.dll", SetLastError = true, CharSet = System.Runtime.InteropServices.CharSet.Unicode)]
    static extern bool MoveFileEx(string de, string para, int flags);
    const int MOVEFILE_REPLACE_EXISTING = 1;
    static long contador;

    // grava inteiro num arquivo temporario e troca de nome por cima do certo. Se o jogo estiver lendo naquela hora
    // (a troca falha enquanto o arquivo esta aberto), tenta de novo a cada 1 ms; depois de 30 tentativas grava direto.
    public static bool GravarInteiro(string arq, byte[] p)
    {
        string tmp = arq + ".tmp";
        try
        {
            using (var fs = new FileStream(tmp, FileMode.Create, FileAccess.Write, FileShare.None))
                fs.Write(p, 0, p.Length);
            // primeiro tenta de novo quase na hora (o jogo segura o arquivo por menos de 1 ms), depois a cada 1 ms
            for (int i = 0; i < 30; i++)
            {
                if (MoveFileEx(tmp, arq, MOVEFILE_REPLACE_EXISTING)) return true;
                if (i < 20) Thread.SpinWait(4000); else Thread.Sleep(1);
            }
        }
        catch { }
        // jeito antigo (v65): grava direto sem trancar
        for (int i = 0; i < 5; i++)
        {
            try
            {
                using (var fs = new FileStream(arq, FileMode.Create, FileAccess.Write, FileShare.ReadWrite | FileShare.Delete))
                    fs.Write(p, 0, p.Length);
                return true;
            }
            catch { Thread.Sleep(2); }
        }
        return false;
    }

    // grava so o pacote mais novo
    // v79: antes gravava direto no remote.json enquanto o jogo lia (o jogo abria o arquivo vazio ou pela metade
    // varias vezes por segundo: o pacote era perdido, os inimigos e o boneco davam tranco e o log enchia de erro).
    // Agora grava inteiro e troca de uma vez, e depois grava remote_n.json com um contador, para o jogo so ler o
    // remote.json quando chega pacote novo.
    static void Gravador()
    {
        string arqN = Path.Combine(Path.GetDirectoryName(remote), "remote_n.json");
        while (true)
        {
            chegou.WaitOne(200);
            byte[] p;
            lock (trava) { p = pendente; pendente = null; }
            if (p == null) continue;
            // correcao auditoria: gravao falhou -> conta (antes o pacote sumia em silencio e o boneco congelava)
            if (GravarInteiro(remote, p))
            {
                contador++;
                if (!GravarInteiro(arqN, System.Text.Encoding.ASCII.GetBytes("{\"n\":" + contador + "}"))) GravFalhas++;
            }
            else GravFalhas++;
        }
    }

    public static long GravFalhas;          // pacotes que o disco nao gravou (mostrado na janela)

    public static void MandarPing()
    {
        try
        {
            byte[] pg = new byte[12];
            pg[0] = (byte)'P'; pg[1] = (byte)'I'; pg[2] = (byte)'N'; pg[3] = (byte)'G';
            long t0 = relogio.ElapsedTicks;
            Array.Copy(BitConverter.GetBytes(t0), 0, pg, 4, 8);
            pingT0s[pingT0i = (pingT0i + 1) & 7] = t0; // eco esperado do NOSSO relogio (anel de 8)
            if (destino != null) udp.Send(pg, pg.Length, destino);
        }
        catch (Exception e) { LogRede("ping", e.Message); }
    }

    static bool Vivo()
    {
        long sem = ultimoRec < 0 ? -1 : relogio.ElapsedMilliseconds - ultimoRec;
        return sem >= 0 && sem < 3000;
    }

    public static string PingTexto()
    {
        string t = Vivo() && pingMedio >= 0 ? ((int)Math.Round(pingMedio)) + " ms" : "--";
        if (PingMaior >= 0) t += "  (maior " + (int)Math.Round(PingMaior) + " ms, " + PingPicos + " acima de 80 ms)";
        PingMaior = -1; PingPicos = 0;
        return t;
    }

    // lido pelo script do jogo: ping medio, ultimo ping e ms desde o ultimo pacote do parceiro
    public static string Json()
    {
        bool v = Vivo();
        long sem = ultimoRec < 0 ? -1 : relogio.ElapsedMilliseconds - ultimoRec;
        return "{\"ping\":" + (v && pingMedio >= 0 ? (int)Math.Round(pingMedio) : -1)
            + ",\"ult\":" + (v && ping >= 0 ? (int)Math.Round(ping) : -1)
            + ",\"sem\":" + sem + "}";
    }
}
