<?php

declare(strict_types=1);

return [
    // Whether anyone may create an account at /auth/register. New accounts are plain users with no
    // servers: an administrator has to give them one. Set REGISTRATION_ENABLED=false to turn it off.
    'enabled' => (bool) env('REGISTRATION_ENABLED', true),
];
