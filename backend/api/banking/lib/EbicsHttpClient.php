<?php
// backend/api/banking/lib/EbicsHttpClient.php
//
// HTTP-Verbindung zur Bank für EBICS. Ersetzt den Client der Bibliothek
// (ebics-api/ebics-client-php), weil dieser die Prüfung des TLS-Zertifikats
// abschaltet. Hier wird das Zertifikat der Bank geprüft; unverschlüsseltes HTTP
// ist nur zu einem Testserver auf dem eigenen Rechner erlaubt.
//
// Wird erst nach vendor/autoload.php geladen (die Basisklasse kommt von dort).

namespace OserpBanking;

use EbicsApi\Ebics\Exceptions\TimeoutEbicsException;
use EbicsApi\Ebics\Models\Http\Request;
use EbicsApi\Ebics\Models\Http\Response;
use EbicsApi\Ebics\Services\HttpClient;

final class EbicsHttpClient extends HttpClient
{
    /** Sekunden bis zum Abbruch eines einzelnen Aufrufs */
    private const TIMEOUT = 120;

    public function post(string $url, Request $request): Response
    {
        $ch = curl_init($url);
        if ($ch === false) {
            throw new \RuntimeException('Verbindung zur Bank lässt sich nicht aufbauen');
        }
        curl_setopt_array($ch, [
            CURLOPT_HTTPHEADER     => ['Content-Type: ' . self::CONTENT_TYPE],
            CURLOPT_POST           => true,
            CURLOPT_POSTFIELDS     => $request->getContent(),
            CURLOPT_RETURNTRANSFER => true,
            CURLOPT_FAILONERROR    => true,
            CURLOPT_FOLLOWLOCATION => false,
            CURLOPT_CONNECTTIMEOUT => 20,
            CURLOPT_TIMEOUT        => self::TIMEOUT,
            CURLOPT_SSL_VERIFYPEER => true,
            CURLOPT_SSL_VERIFYHOST => 2,
            CURLOPT_PROTOCOLS      => CURLPROTO_HTTPS | CURLPROTO_HTTP,
        ]);
        $contents = curl_exec($ch);
        $error = curl_errno($ch) ? curl_error($ch) : '';
        curl_close($ch);

        if (!is_string($contents) || $contents === '') {
            throw new TimeoutEbicsException('Die Bank antwortet nicht' . ($error !== '' ? ': ' . $error : ''));
        }
        return $this->createResponse($contents);
    }
}
