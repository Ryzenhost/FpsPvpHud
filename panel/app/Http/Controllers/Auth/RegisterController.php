<?php

declare(strict_types=1);

namespace Pterodactyl\Http\Controllers\Auth;

use Illuminate\Contracts\View\View;
use Illuminate\Http\RedirectResponse;
use Illuminate\Http\Request;
use Pterodactyl\Actions\Users\CreateUser;
use Pterodactyl\Contracts\Users\CompletesLogins;
use Pterodactyl\Facades\Activity;
use Pterodactyl\Http\Controllers\Controller;
use Pterodactyl\Models\User;

/**
 * Self-service sign up. The account is a plain user: it owns no servers and cannot reach the admin
 * area, so an administrator has to give it a server (or add it as a subuser) before it can do anything.
 */
class RegisterController extends Controller
{
    public function show(): View
    {
        return view('templates.auth.register', ['enabled' => $this->enabled()]);
    }

    public function store(Request $request, CompletesLogins $logins): RedirectResponse
    {
        abort_unless($this->enabled(), 404);

        $rules = CreateUser::rules();
        $data = $request->validate([
            'username' => $rules['username'],
            'email' => $rules['email'],
            'password' => ['required', 'confirmed', ...CreateUser::passwordRules()],
        ]);

        $user = User::query()->create([
            'username' => $data['username'],
            'email' => $data['email'],
            'password' => $data['password'],
            'name_first' => $data['username'],
            'name_last' => 'User',
            'root_admin' => false,
        ]);

        Activity::event('user:user.create')
            ->subject($user)
            ->property(['email' => $user->email, 'username' => $user->username, 'admin' => false, 'self_registered' => true])
            ->log();

        $logins->establish($user->refresh());

        return redirect('/');
    }

    private function enabled(): bool
    {
        return (bool) config('registration.enabled');
    }
}
