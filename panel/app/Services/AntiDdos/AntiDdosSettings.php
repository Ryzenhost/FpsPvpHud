<?php

declare(strict_types=1);

namespace Pterodactyl\Services\AntiDdos;

use Illuminate\Support\Facades\File;

/**
 * The panel's anti-DDoS settings.
 *
 * The panel (running as the web user) only stores the settings in a JSON file. A root-owned helper
 * on the machine (`godpanel-antiddos`, installed by install.sh) watches that file, re-validates every
 * value and turns it into nftables rules, then writes its state to STATUS_FILE for the admin page.
 */
class AntiDdosSettings
{
    public const string STATUS_FILE = '/var/lib/godpanel/antiddos-status.json';

    /** @return array<string, mixed> */
    public static function defaults(): array
    {
        return [
            'enabled' => true,
            // Ports the protection covers: the game ports of this machine.
            'ports' => '25565-25575',
            // New TCP connections per second one address may open, with a burst allowance.
            'tcp_rate' => 10,
            'tcp_burst' => 20,
            // Simultaneous connections one address may hold (0 = no limit).
            'max_connections' => 50,
            // An address that breaks a limit is banned this long (0 = only drop the excess).
            'ban_minutes' => 10,
            // Packets per second one address may send to the protected UDP ports (Bedrock).
            'udp_enabled' => false,
            'udp_rate' => 200,
            'udp_burst' => 400,
            // Echo requests per second answered by the machine (0 = no limit).
            'icmp_rate' => 5,
            'syn_cookies' => true,
            'drop_invalid' => true,
            'whitelist' => [],
            'blacklist' => [],
            'flush_nonce' => 0,
            'updated_at' => null,
        ];
    }

    public static function path(): string
    {
        return storage_path('app'.DIRECTORY_SEPARATOR.'antiddos.json');
    }

    /** @return array<string, mixed> */
    public function get(): array
    {
        $saved = [];
        if (is_file(self::path())) {
            $decoded = json_decode((string) File::get(self::path()), true);
            $saved = is_array($decoded) ? $decoded : [];
        }

        return array_replace(self::defaults(), array_intersect_key($saved, self::defaults()));
    }

    /**
     * @param  array<string, mixed>  $values  already validated
     * @return array<string, mixed>
     */
    public function save(array $values): array
    {
        $current = $this->get();
        $next = array_replace($current, array_intersect_key($values, self::defaults()));
        $next['ports'] = self::normalizePorts((string) $next['ports']);
        $next['whitelist'] = self::cleanList($next['whitelist']);
        $next['blacklist'] = self::cleanList($next['blacklist']);
        $next['flush_nonce'] = (int) $current['flush_nonce'];
        $next['updated_at'] = now()->toIso8601String();

        $this->write($next);

        return $next;
    }

    /** Ask the helper to drop every temporary ban. */
    public function flushBans(): void
    {
        $settings = $this->get();
        $settings['flush_nonce'] = (int) $settings['flush_nonce'] + 1;
        $settings['updated_at'] = now()->toIso8601String();
        $this->write($settings);
    }

    /**
     * What the helper last reported; null when it is not installed or has not run yet.
     *
     * @return array<string, mixed>|null
     */
    public function status(): ?array
    {
        if (! is_file(self::STATUS_FILE)) {
            return null;
        }

        $decoded = json_decode((string) @file_get_contents(self::STATUS_FILE), true);

        return is_array($decoded) ? $decoded : null;
    }

    /** A comma separated list of ports and port ranges, each within 1-65535. */
    public static function validPorts(string $value): bool
    {
        $value = str_replace(' ', '', $value);
        if ($value === '' || preg_match('/^\d{1,5}(-\d{1,5})?(,\d{1,5}(-\d{1,5})?)*$/', $value) !== 1) {
            return false;
        }

        foreach (explode(',', $value) as $part) {
            $range = array_map('intval', explode('-', $part));
            if ($range[0] < 1 || max($range) > 65535 || (isset($range[1]) && $range[0] > $range[1])) {
                return false;
            }
        }

        return true;
    }

    public static function normalizePorts(string $value): string
    {
        return implode(',', array_unique(explode(',', str_replace(' ', '', $value))));
    }

    /** An IPv4/IPv6 address, or a network such as 203.0.113.0/24. */
    public static function validAddress(string $value): bool
    {
        $value = trim($value);
        if (filter_var($value, FILTER_VALIDATE_IP) !== false) {
            return true;
        }

        if (! str_contains($value, '/')) {
            return false;
        }

        [$address, $bits] = explode('/', $value, 2);
        if (preg_match('/^\d{1,3}$/', $bits) !== 1) {
            return false;
        }

        if (filter_var($address, FILTER_VALIDATE_IP, FILTER_FLAG_IPV4) !== false) {
            return (int) $bits <= 32;
        }

        return filter_var($address, FILTER_VALIDATE_IP, FILTER_FLAG_IPV6) !== false && (int) $bits <= 128;
    }

    /**
     * @param  mixed  $list
     * @return list<string>
     */
    private static function cleanList(mixed $list): array
    {
        $out = [];
        foreach (is_array($list) ? $list : [] as $item) {
            $item = trim((string) $item);
            if ($item !== '' && self::validAddress($item)) {
                $out[] = $item;
            }
        }

        return array_values(array_unique($out));
    }

    /** @param  array<string, mixed>  $settings */
    private function write(array $settings): void
    {
        File::ensureDirectoryExists(dirname(self::path()));
        // Replaced atomically, so the helper never reads a half-written file.
        File::replace(self::path(), json_encode($settings, JSON_PRETTY_PRINT | JSON_UNESCAPED_SLASHES)."\n");
    }
}
