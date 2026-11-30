<?php
// Sony Meet — jembatan ke LiveKit RoomService (Twirp HTTP).
// Dipanggil oleh api.php (action 'send') SETELAH pesan tersimpan di database.
//  1) ctl 'mute'   -> mikrofon peserta dibisukan langsung oleh SERVER LiveKit (tidak menunggu polling, tidak bisa "ngeleg").
//  2) ctl 'camoff' -> kamera peserta dimatikan oleh SERVER LiveKit.
//  3) chat / react / ctl diteruskan sebagai data-packet LiveKit (topic 'sm') supaya aplikasi native menerimanya seketika.
// Semua kegagalan diabaikan (sistem lama via polling tetap berjalan seperti sebelumnya).
require_once __DIR__ . '/lk-token.php';

function lkb_cfg(): ?array
{
    $f = __DIR__ . '/lk-config.php';
    if (!is_file($f)) {
        return null;
    }
    $lk = require $f;
    if (!is_array($lk) || empty($lk['url']) || empty($lk['key']) || empty($lk['secret'])) {
        return null;
    }
    if (strpos((string)$lk['key'], 'ISI_') === 0 || strpos((string)$lk['secret'], 'ISI_') === 0) {
        return null;
    }
    return $lk;
}

function lkb_http_base(string $url): string
{
    $url = rtrim($url, '/');
    if (strpos($url, 'wss://') === 0) {
        return 'https://' . substr($url, 6);
    }
    if (strpos($url, 'ws://') === 0) {
        return 'http://' . substr($url, 5);
    }
    return $url;
}

/** Token admin singkat (5 menit) khusus satu ruang. */
function lkb_admin_token(array $lk, string $room): string
{
    $now = time();
    $head = ['alg' => 'HS256', 'typ' => 'JWT'];
    $claims = [
        'iss' => (string)$lk['key'], 'sub' => 'sm-bridge',
        'nbf' => $now - 10, 'exp' => $now + 300,
        'video' => ['room' => $room, 'roomAdmin' => true, 'roomList' => false],
    ];
    $in = lk_b64(json_encode($head)) . '.' . lk_b64(json_encode($claims, JSON_UNESCAPED_UNICODE));
    return $in . '.' . lk_b64(hash_hmac('sha256', $in, (string)$lk['secret'], true));
}

function lkb_handle(array $lk, string $room, string $method, array $payload)
{
    $ch = curl_init(lkb_http_base((string)$lk['url']) . '/twirp/livekit.RoomService/' . $method);
    curl_setopt_array($ch, [
        CURLOPT_POST => true,
        CURLOPT_POSTFIELDS => json_encode($payload, JSON_UNESCAPED_UNICODE),
        CURLOPT_HTTPHEADER => ['Content-Type: application/json', 'Authorization: Bearer ' . lkb_admin_token($lk, $room)],
        CURLOPT_RETURNTRANSFER => true,
        CURLOPT_CONNECTTIMEOUT => 2,
        CURLOPT_TIMEOUT => 4,
    ]);
    return $ch;
}

/** Satu panggilan Twirp; mengembalikan array JSON atau null bila gagal. */
function lkb_call(array $lk, string $room, string $method, array $payload): ?array
{
    $ch = lkb_handle($lk, $room, $method, $payload);
    $res = curl_exec($ch);
    $code = (int)curl_getinfo($ch, CURLINFO_HTTP_CODE);
    curl_close($ch);
    if ($res === false || $code !== 200) {
        return null;
    }
    $j = json_decode((string)$res, true);
    return is_array($j) ? $j : [];
}

/** Banyak panggilan sekaligus (paralel) — dipakai untuk "bisukan semua" 30-50 peserta. */
function lkb_multi(array $lk, string $room, string $method, array $payloads): int
{
    if (!$payloads) {
        return 0;
    }
    $mh = curl_multi_init();
    $hs = [];
    foreach ($payloads as $p) {
        $h = lkb_handle($lk, $room, $method, $p);
        curl_multi_add_handle($mh, $h);
        $hs[] = $h;
    }
    do {
        $st = curl_multi_exec($mh, $running);
        if ($running) {
            curl_multi_select($mh, 0.5);
        }
    } while ($running && $st === CURLM_OK);
    $ok = 0;
    foreach ($hs as $h) {
        if ((int)curl_getinfo($h, CURLINFO_HTTP_CODE) === 200) {
            $ok++;
        }
        curl_multi_remove_handle($mh, $h);
        curl_close($h);
    }
    curl_multi_close($mh);
    return $ok;
}

/** Sumber track dari JSON Twirp (enum bisa berupa string atau angka; nilai 0 bisa tidak dikirim). */
function lkb_source(array $t): string
{
    $map = [0 => 'UNKNOWN', 1 => 'CAMERA', 2 => 'MICROPHONE', 3 => 'SCREEN_SHARE', 4 => 'SCREEN_SHARE_AUDIO'];
    $s = $t['source'] ?? 0;
    $s = is_int($s) ? ($map[$s] ?? 'UNKNOWN') : strtoupper((string)$s);
    if ($s === 'UNKNOWN') {
        $ty = $t['type'] ?? 0; // AUDIO=0, VIDEO=1
        $ty = is_int($ty) ? ($ty === 0 ? 'AUDIO' : 'VIDEO') : strtoupper((string)$ty);
        $s = $ty === 'AUDIO' ? 'MICROPHONE' : 'CAMERA';
    }
    return $s;
}

/** Bisukan mic / matikan kamera lewat server. $target null = semua peserta kecuali pengirim (host). */
function lkb_force_mute(array $lk, string $room, string $fromId, ?string $target, string $source): int
{
    $list = lkb_call($lk, $room, 'ListParticipants', ['room' => $room]);
    if ($list === null) {
        return 0;
    }
    $jobs = [];
    foreach (($list['participants'] ?? []) as $pt) {
        $id = (string)($pt['identity'] ?? '');
        if ($id === '' || $id === $fromId) {
            continue;
        }
        if ($target !== null && $id !== $target) {
            continue;
        }
        foreach (($pt['tracks'] ?? []) as $t) {
            if (!empty($t['muted']) || empty($t['sid'])) {
                continue;
            }
            if (lkb_source($t) === $source) {
                $jobs[] = ['room' => $room, 'identity' => $id, 'track_sid' => (string)$t['sid'], 'muted' => true];
            }
        }
    }
    return lkb_multi($lk, $room, 'MutePublishedTrack', $jobs);
}

/** Dipanggil dari api.php. Tidak pernah melempar exception keluar. */
function lkb_after_send(string $code, string $fromId, ?string $to, string $type, string $payload, int $msgId, int $ts): void
{
    try {
        if (!in_array($type, ['chat', 'react', 'ctl'], true) || !function_exists('curl_init')) {
            return;
        }
        $lk = lkb_cfg();
        if (!$lk) {
            return;
        }
        $room = 'sm-' . $code;
        if ($type === 'ctl') {
            $b = json_decode($payload, true);
            $cmd = is_array($b) ? (string)($b['cmd'] ?? '') : '';
            if ($cmd === 'mute') {
                lkb_force_mute($lk, $room, $fromId, $to, 'MICROPHONE');
            } elseif ($cmd === 'camoff') {
                lkb_force_mute($lk, $room, $fromId, $to, 'CAMERA');
            }
        }
        $packet = json_encode(['v' => 1, 'id' => $msgId, 'type' => $type, 'from' => $fromId, 'to' => $to, 'body' => $payload, 'ts' => $ts], JSON_UNESCAPED_UNICODE);
        $req = ['room' => $room, 'data' => base64_encode($packet), 'kind' => 0, 'topic' => 'sm']; // 0 = RELIABLE
        if ($to !== null) {
            $req['destination_identities'] = [$to];
        }
        lkb_call($lk, $room, 'SendData', $req);
    } catch (\Throwable $e) {
        // abaikan: jalur polling lama tetap mengantar pesan
    }
}
