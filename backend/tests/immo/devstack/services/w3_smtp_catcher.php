<?php
// Fang-Server für den Versandtest (w3): nimmt E-Mails auf 127.0.0.1 an und zählt sie in <dir>/smtp_count.txt. Nichts geht weiter.
// Aufruf: php w3_smtp_catcher.php <port> <dir> [ms-Verzögerung-bei-DATA] [fail-rcpt-Adresse]
[$_, $port, $dir] = $argv; $delay = (int)($argv[3] ?? 0); $failRcpt = $argv[4] ?? '';
$srv = stream_socket_server('tcp://127.0.0.1:'.$port, $en, $es);
while (true) {
    $c = @stream_socket_accept($srv, 3600);
    if (!$c) continue;
    fwrite($c, "220 catcher\r\n");
    $data = false; $buf = ''; $rcpt = ''; $n = 0;
    while (($l = fgets($c, 65536)) !== false) {
        if ($data) { $buf .= $l; if ($l === ".\r\n") { $data = false; if ($delay) usleep($delay * 1000);
            file_put_contents($dir.'/smtp_count.txt', ((int)@file_get_contents($dir.'/smtp_count.txt')) + 1);
            file_put_contents($dir.'/smtp_rcpt.log', $rcpt."\n", FILE_APPEND); fwrite($c, "250 queued\r\n"); } continue; }
        $u = strtoupper(substr($l, 0, 4));
        if ($u === 'EHLO') fwrite($c, "250-catcher\r\n250 AUTH LOGIN\r\n");
        elseif ($u === 'AUTH') fwrite($c, "334 VXNlcm5hbWU6\r\n");
        elseif ($n < 2 && !in_array($u, ['DATA', 'QUIT', 'RSET', 'NOOP'], true) && preg_match('~^[A-Za-z0-9+/=]{4,}\r\n$~', $l)) { $n++; fwrite($c, $n % 2 ? "334 UGFzc3dvcmQ6\r\n" : "235 ok\r\n"); }
        elseif ($u === 'MAIL') fwrite($c, "250 ok\r\n");
        elseif ($u === 'RCPT') { $rcpt = trim($l); if ($failRcpt !== '' && str_contains($l, $failRcpt)) fwrite($c, "550 no such user\r\n"); else fwrite($c, "250 ok\r\n"); }
        elseif ($u === 'DATA') { $data = true; $buf = ''; fwrite($c, "354 go\r\n"); }
        elseif ($u === 'QUIT') { fwrite($c, "221 bye\r\n"); break; }
        else fwrite($c, "250 ok\r\n");
    }
    fclose($c);
}
