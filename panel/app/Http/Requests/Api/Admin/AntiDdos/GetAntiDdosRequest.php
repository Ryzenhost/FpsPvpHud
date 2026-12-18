<?php

declare(strict_types=1);

namespace Pterodactyl\Http\Requests\Api\Admin\AntiDdos;

use Pterodactyl\Http\Requests\Api\Admin\AdminApiRequest;

class GetAntiDdosRequest extends AdminApiRequest
{
    /** No specific permission: root administrators only. */
    public function permissions(): array
    {
        return [];
    }
}
