<?php

declare(strict_types=1);

namespace Pterodactyl\Http\Requests\Api\Admin\AntiDdos;

use Closure;
use Pterodactyl\Http\Requests\Api\Admin\AdminApiRequest;
use Pterodactyl\Services\AntiDdos\AntiDdosSettings;

class UpdateAntiDdosRequest extends AdminApiRequest
{
    /** No specific permission: root administrators only. */
    public function permissions(): array
    {
        return [];
    }

    /** @return array<string, mixed> */
    public function rules(): array
    {
        $address = function (string $attribute, mixed $value, Closure $fail): void {
            if (! is_string($value) || ! AntiDdosSettings::validAddress($value)) {
                $fail('Each entry must be an IP address or a network such as 203.0.113.0/24.');
            }
        };

        return [
            'enabled' => ['required', 'boolean'],
            'ports' => ['required', 'string', 'max:200', function (string $attribute, mixed $value, Closure $fail): void {
                if (! is_string($value) || ! AntiDdosSettings::validPorts($value)) {
                    $fail('Enter ports and ranges between 1 and 65535, separated by commas (for example 25565-25575,19132).');
                }
            }],
            'tcp_rate' => ['required', 'integer', 'min:1', 'max:10000'],
            'tcp_burst' => ['required', 'integer', 'min:1', 'max:100000'],
            'max_connections' => ['required', 'integer', 'min:0', 'max:100000'],
            'ban_minutes' => ['required', 'integer', 'min:0', 'max:10080'],
            'udp_enabled' => ['required', 'boolean'],
            'udp_rate' => ['required', 'integer', 'min:1', 'max:1000000'],
            'udp_burst' => ['required', 'integer', 'min:1', 'max:1000000'],
            'icmp_rate' => ['required', 'integer', 'min:0', 'max:10000'],
            'syn_cookies' => ['required', 'boolean'],
            'drop_invalid' => ['required', 'boolean'],
            'whitelist' => ['present', 'array', 'max:200'],
            'whitelist.*' => ['string', 'max:64', $address],
            'blacklist' => ['present', 'array', 'max:500'],
            'blacklist.*' => ['string', 'max:64', $address],
        ];
    }
}
