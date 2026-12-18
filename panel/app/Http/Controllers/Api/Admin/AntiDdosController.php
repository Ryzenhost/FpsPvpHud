<?php

declare(strict_types=1);

namespace Pterodactyl\Http\Controllers\Api\Admin;

use Illuminate\Http\JsonResponse;
use Pterodactyl\Http\Requests\Api\Admin\AntiDdos\GetAntiDdosRequest;
use Pterodactyl\Http\Requests\Api\Admin\AntiDdos\UpdateAntiDdosRequest;
use Pterodactyl\Services\AntiDdos\AntiDdosSettings;

/**
 * Settings of the anti-DDoS firewall rules the root helper applies on this machine.
 */
class AntiDdosController extends AdminApiController
{
    public function show(GetAntiDdosRequest $request, AntiDdosSettings $settings): JsonResponse
    {
        return $this->respond($settings);
    }

    public function update(UpdateAntiDdosRequest $request, AntiDdosSettings $settings): JsonResponse
    {
        $settings->save($request->validated());

        return $this->respond($settings);
    }

    public function flush(GetAntiDdosRequest $request, AntiDdosSettings $settings): JsonResponse
    {
        $settings->flushBans();

        return $this->respond($settings);
    }

    private function respond(AntiDdosSettings $settings): JsonResponse
    {
        $current = $settings->get();
        unset($current['flush_nonce']);

        return new JsonResponse(['data' => ['settings' => $current, 'status' => $settings->status()]]);
    }
}
