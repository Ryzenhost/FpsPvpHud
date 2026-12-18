<?php

declare(strict_types=1);

namespace Pterodactyl\Services\Extensions;

use GuzzleHttp\Exception\TransferException;
use Illuminate\Http\Client\ConnectionException;
use Illuminate\Support\Facades\File;
use Illuminate\Support\Facades\Http;
use Illuminate\Support\Str;
use Psr\Http\Message\RequestInterface;
use Psr\Http\Message\ResponseInterface;
use Psr\Http\Message\UriInterface;
use Pterodactyl\Exceptions\Extensions\InvalidExtensionException;
use Throwable;

/**
 * Downloads an extension package from a link an administrator pastes in: a GitHub repository
 * (https://github.com/owner/repo, optionally /tree/<branch> or /releases/tag/<tag>), a GitHub
 * release asset, or a direct .zip/.pteroext link on a host the panel was configured to allow.
 *
 * Installing an extension runs its code on the panel, exactly as an uploaded package does, so
 * this is available to the administrators who may install extensions and to nobody else. Only
 * https links to GitHub or to hosts listed in `extensions.link_installs.hosts` are fetched,
 * every redirect is checked against the same rule, and other hosts must not resolve to private
 * addresses.
 */
class ExtensionLinkDownloader
{
    public const int MAX_PACKAGE_BYTES = ExtensionUrlDownloader::MAX_PACKAGE_BYTES;

    /** Hosts GitHub serves repository archives and release assets from. */
    public const array GITHUB_HOSTS = [
        'github.com',
        'www.github.com',
        'codeload.github.com',
        'objects.githubusercontent.com',
        'release-assets.githubusercontent.com',
        'raw.githubusercontent.com',
    ];

    private const string SEGMENT = '/^[A-Za-z0-9_.\-]+$/D';

    public function enabled(): bool
    {
        return (bool) config('extensions.link_installs.enabled');
    }

    /** Whether a link is one this downloader fetches (GitHub or a configured host) rather than a signed install URL. */
    public function handles(string $link): bool
    {
        $host = parse_url(mb_trim($link), PHP_URL_HOST);
        if (! $this->enabled() || ! is_string($host)) {
            return false;
        }

        $host = mb_strtolower($host);

        return in_array($host, self::GITHUB_HOSTS, true)
            || in_array($host, array_map(mb_strtolower(...), array_map(strval(...), (array) config('extensions.link_installs.hosts', []))), true);
    }

    /**
     * The address a pasted link downloads a package from.
     *
     * @throws InvalidExtensionException
     */
    public function resolve(string $link): string
    {
        throw_unless($this->enabled(), InvalidExtensionException::class, 'Installing extensions from a link is disabled on this panel.');

        $link = mb_trim($link);
        $parts = parse_url($link);
        throw_if($parts === false || ! isset($parts['host']) || mb_strtolower((string) ($parts['scheme'] ?? '')) !== 'https', InvalidExtensionException::class, 'Enter an https:// link to a GitHub repository or to a .zip or .pteroext package.');
        throw_if(isset($parts['user']) || isset($parts['pass']), InvalidExtensionException::class, 'The link cannot contain a username or password.');

        $host = mb_strtolower($parts['host']);
        $this->assertHostAllowed($host);

        if (! in_array($host, ['github.com', 'www.github.com'], true)) {
            return $link;
        }

        $segments = array_values(array_filter(explode('/', $parts['path'] ?? ''), fn (string $segment): bool => $segment !== ''));
        throw_if(count($segments) < 2 || preg_match(self::SEGMENT, $segments[0]) !== 1 || preg_match(self::SEGMENT, $segments[1]) !== 1, InvalidExtensionException::class, 'Enter the link of a GitHub repository, such as https://github.com/owner/repo.');

        $owner = $segments[0];
        $repository = str_ends_with($segments[1], '.git') ? mb_substr($segments[1], 0, -4) : $segments[1];
        $base = "https://github.com/{$owner}/{$repository}";
        $rest = array_slice($segments, 2);

        if ($rest === []) {
            return "{$base}/archive/HEAD.zip";
        }

        if ($rest[0] === 'tree' && count($rest) >= 2) {
            return "{$base}/archive/".$this->encodePath(array_slice($rest, 1)).'.zip';
        }

        if ($rest[0] === 'releases' && ($rest[1] ?? null) === 'tag' && count($rest) >= 3) {
            return "{$base}/archive/refs/tags/".$this->encodePath(array_slice($rest, 2)).'.zip';
        }

        // A release asset or an archive link already points at a file.
        if (($rest[0] === 'releases' && ($rest[1] ?? null) === 'download') || $rest[0] === 'archive') {
            return $link;
        }

        throw new InvalidExtensionException('That GitHub link is not a repository, branch, release or package link.');
    }

    /**
     * Downloads the package a link points at and returns the path of the archive. The caller
     * owns the file and deletes it once the package is installed.
     *
     * @throws InvalidExtensionException
     */
    public function download(string $link): string
    {
        $url = $this->resolve($link);
        $path = storage_path('app'.DIRECTORY_SEPARATOR.'extensions-tmp'.DIRECTORY_SEPARATOR.Str::random(12).'.zip');
        File::ensureDirectoryExists(dirname($path));

        try {
            $response = Http::withHeaders(['User-Agent' => 'GodPanel-Extension-Installer'])
                ->connectTimeout(10)
                ->timeout(120)
                ->sink($path)
                ->withOptions([
                    'allow_redirects' => [
                        'max' => 5,
                        'strict' => true,
                        'protocols' => ['https'],
                        'on_redirect' => function (RequestInterface $request, ResponseInterface $response, UriInterface $uri): void {
                            $this->assertHostAllowed(mb_strtolower($uri->getHost()));
                        },
                    ],
                    'on_headers' => $this->assertWithinSizeLimit(...),
                ])
                ->get($url);

            throw_unless($response->successful(), InvalidExtensionException::class, "The download was refused (HTTP {$response->status()}). Check that the link is public and the repository exists.");
            throw_if(File::size($path) > self::MAX_PACKAGE_BYTES, InvalidExtensionException::class, 'The extension package is larger than the panel accepts.');
        } catch (Throwable $throwable) {
            rescue(fn () => File::delete($path));

            // Guzzle wraps whatever the redirect and header checks throw.
            $refusal = $throwable instanceof InvalidExtensionException ? $throwable : ($throwable->getPrevious() ?? $throwable);
            throw_if($refusal instanceof InvalidExtensionException, $refusal);
            throw_unless($throwable instanceof ConnectionException || $throwable instanceof TransferException, $throwable);

            throw new InvalidExtensionException('Could not download the extension. Please try again.', $throwable->getCode(), previous: $throwable);
        }

        return $path;
    }

    /**
     * @throws InvalidExtensionException
     */
    private function assertHostAllowed(string $host): void
    {
        if (in_array($host, self::GITHUB_HOSTS, true)) {
            return;
        }

        $allowed = array_map(mb_strtolower(...), array_map(strval(...), (array) config('extensions.link_installs.hosts', [])));
        throw_unless(in_array($host, $allowed, true), InvalidExtensionException::class, sprintf('Links to %s are not allowed. Extensions can be installed from GitHub, or from hosts listed in EXTENSIONS_LINK_HOSTS.', $host));

        $addresses = gethostbynamel($host);
        throw_if($addresses === false || $addresses === [], InvalidExtensionException::class, "Could not resolve {$host}.");
        foreach ($addresses as $address) {
            throw_if(filter_var($address, FILTER_VALIDATE_IP, FILTER_FLAG_NO_PRIV_RANGE | FILTER_FLAG_NO_RES_RANGE) === false, InvalidExtensionException::class, "{$host} resolves to a private address.");
        }
    }

    /** @param  list<string>  $segments */
    private function encodePath(array $segments): string
    {
        throw_if(in_array('..', $segments, true), InvalidExtensionException::class, 'The link names an invalid branch or tag.');

        return implode('/', array_map(rawurlencode(...), $segments));
    }

    /** Refuse a package that declares itself too large before any of it is written to disk. */
    private function assertWithinSizeLimit(ResponseInterface $response): void
    {
        $length = filter_var($response->getHeaderLine('Content-Length'), FILTER_VALIDATE_INT);
        throw_if(
            $length !== false && $length > self::MAX_PACKAGE_BYTES,
            InvalidExtensionException::class,
            'The extension package is larger than the panel accepts.',
        );
    }
}
