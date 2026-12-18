<!DOCTYPE html>
<html lang="en">
<head>
    <meta charset="utf-8">
    <meta name="viewport" content="width=device-width, initial-scale=1">
    <title>{{ config('app.name', 'GodPanel') }} - Create account</title>
    <meta name="robots" content="noindex">
    <style>
        :root { color-scheme: dark; --bg: #0e0b1a; --card: #1a1530; --border: #2f2752; --text: #ece9f8; --muted: #9a93bd; --primary: #7c4dff; --danger: #ff6b81; }
        * { box-sizing: border-box; }
        body { margin: 0; min-height: 100vh; display: flex; align-items: center; justify-content: center; padding: 24px; background: var(--bg); color: var(--text); font-family: system-ui, -apple-system, "Segoe UI", Roboto, sans-serif; }
        .card { width: 100%; max-width: 420px; background: var(--card); border: 1px solid var(--border); border-radius: 12px; padding: 28px; }
        h1 { margin: 0 0 4px; font-size: 1.4rem; }
        p.sub { margin: 0 0 20px; color: var(--muted); font-size: .9rem; }
        label { display: block; margin: 16px 0 6px; font-size: .85rem; color: var(--muted); }
        input { width: 100%; padding: 11px 12px; border-radius: 8px; border: 1px solid var(--border); background: #120e24; color: var(--text); font-size: 1rem; }
        input:focus { outline: 2px solid var(--primary); outline-offset: 1px; }
        button { width: 100%; margin-top: 22px; padding: 12px; border: 0; border-radius: 8px; background: var(--primary); color: #fff; font-size: 1rem; font-weight: 600; cursor: pointer; }
        .errors { margin: 0 0 4px; padding: 10px 12px; border-radius: 8px; background: rgba(255, 107, 129, .12); color: var(--danger); font-size: .88rem; }
        .errors ul { margin: 0; padding-left: 18px; }
        .note { margin-top: 18px; font-size: .82rem; color: var(--muted); }
        a { color: #b79cff; }
        .foot { margin-top: 16px; text-align: center; font-size: .9rem; }
    </style>
</head>
<body>
<main class="card">
    <h1>{{ config('app.name', 'GodPanel') }}</h1>
    @if(! $enabled)
        <p class="sub">Registration is turned off on this panel.</p>
        <div class="foot"><a href="{{ url('/auth/login') }}">Back to login</a></div>
    @else
        <p class="sub">Create an account</p>
        @if($errors->any())
            <div class="errors">
                <ul>
                    @foreach($errors->all() as $error)
                        <li>{{ $error }}</li>
                    @endforeach
                </ul>
            </div>
        @endif
        <form method="POST" action="{{ url('/auth/register') }}">
            @csrf
            <label for="username">Username</label>
            <input id="username" name="username" value="{{ old('username') }}" autocomplete="username" autocapitalize="none" required>
            <label for="email">Email</label>
            <input id="email" name="email" type="email" value="{{ old('email') }}" autocomplete="email" required>
            <label for="password">Password</label>
            <input id="password" name="password" type="password" autocomplete="new-password" required>
            <label for="password_confirmation">Confirm password</label>
            <input id="password_confirmation" name="password_confirmation" type="password" autocomplete="new-password" required>
            <button type="submit">Create account</button>
        </form>
        <p class="note">New accounts start with no servers. An administrator has to give you one.</p>
        <div class="foot">Already have an account? <a href="{{ url('/auth/login') }}">Log in</a></div>
    @endif
</main>
</body>
</html>
