<?php

declare(strict_types=1);

namespace Pterodactyl\Services\Extensions;

use Illuminate\Support\Facades\File;
use Illuminate\Support\Str;
use Pterodactyl\Exceptions\Extensions\InvalidExtensionException;
use Pterodactyl\Services\Themes\ThemeDefinition;
use Pterodactyl\Services\Themes\ThemeRepository;
use Symfony\Component\Yaml\Exception\ParseException;
use Symfony\Component\Yaml\Yaml;

/**
 * Turns an unpacked Blueprint (.blueprint) theme into a theme package of this panel.
 *
 * A Blueprint package is a zip with a conf.yml. Only its dashboard stylesheet (`dashboard.css`)
 * is imported: it becomes this panel's `dist/theme.css`, wrapped in a generated extension.json
 * of type "theme", so the normal install, enable and activate flow applies. Blueprint's PHP,
 * routes, views and admin stylesheet are not imported.
 */
final class BlueprintThemeConverter
{
    public const string FILENAME = 'conf.yml';

    public const int MAX_CSS_BYTES = 2 * 1024 * 1024;

    /** Top-level files kept next to the generated manifest and stylesheet. */
    private const array KEEP = ['extension.json', 'dist', 'LICENSE', 'LICENSE.md', 'LICENSE.txt', 'README.md'];

    /**
     * Blueprint themes name their own colors; these are the ones used by popular themes
     * (Darkenate, Recolor), mapped to the panel's tokens when the stylesheet declares them.
     */
    private const array TOKEN_MAP = [
        '--background' => '--background-color',
        '--card' => '--item-color',
        '--popover' => '--item-secondary-color',
        '--border' => '--item-secondary-color',
    ];

    /**
     * The directory holding a Blueprint conf.yml (and no extension.json) inside an unpacked
     * archive, or null when the archive is not a Blueprint package.
     */
    public function find(string $directory): ?string
    {
        $directory = mb_rtrim($directory, '/\\');
        if (is_file($directory.DIRECTORY_SEPARATOR.ExtensionManifest::FILENAME)) {
            return null;
        }

        if (is_file($directory.DIRECTORY_SEPARATOR.self::FILENAME)) {
            return $directory;
        }

        $candidates = glob($directory.'/*/'.self::FILENAME) ?: [];
        if (count($candidates) === 1 && ! is_file(dirname($candidates[0]).DIRECTORY_SEPARATOR.ExtensionManifest::FILENAME)) {
            return dirname($candidates[0]);
        }

        return null;
    }

    /**
     * Writes extension.json and dist/theme.css into the unpacked package and returns its root.
     *
     * @throws InvalidExtensionException
     */
    public function convert(string $root): string
    {
        $root = mb_rtrim($root, '/\\');

        try {
            $conf = Yaml::parse(File::get($root.DIRECTORY_SEPARATOR.self::FILENAME));
        } catch (ParseException $parseException) {
            throw new InvalidExtensionException('The Blueprint conf.yml is not valid YAML: '.$parseException->getMessage(), 0, $parseException);
        }

        $info = is_array($conf) && is_array($conf['info'] ?? null) ? $conf['info'] : [];
        $identifier = $this->text($info['identifier'] ?? null);
        $name = $this->text($info['name'] ?? null) ?? $identifier;
        throw_if($identifier === null || $name === null, InvalidExtensionException::class, 'The Blueprint conf.yml must name the extension (info.name and info.identifier).');

        $dashboard = is_array($conf['dashboard'] ?? null) ? $this->text($conf['dashboard']['css'] ?? null) : null;
        throw_if($dashboard === null, InvalidExtensionException::class, 'This Blueprint extension has no dashboard stylesheet (dashboard.css in conf.yml), so there is no theme to import.');

        $stylesheet = $this->readStylesheet($root, $dashboard);
        $id = $this->identifier($identifier);
        $icon = $this->icon($root, $this->text($info['icon'] ?? null));

        File::deleteDirectory($root.DIRECTORY_SEPARATOR.'dist');
        File::ensureDirectoryExists($root.DIRECTORY_SEPARATOR.'dist');
        File::put($root.DIRECTORY_SEPARATOR.ThemeDefinition::STYLESHEET, $this->stylesheet($stylesheet, $name, $identifier, $this->text($info['author'] ?? null)));

        $manifest = array_filter([
            'id' => $id,
            'type' => 'theme',
            'name' => $name,
            'version' => $this->version($this->text($info['version'] ?? null)),
            'requires' => ['panel' => '^2.0.0-dev', 'sdk' => '>='.config()->string('extensions.sdk_version').' <3.0'],
            'description' => $this->text($info['description'] ?? null),
            'author' => $this->text($info['author'] ?? null),
            'icon' => $icon ?? 'palette',
            'theme' => [
                'extends' => ThemeRepository::CLASSIC,
                'stylesheet' => ThemeDefinition::STYLESHEET,
                'schemes' => ['dark'],
            ],
        ], fn (mixed $value): bool => $value !== null);

        File::put($root.DIRECTORY_SEPARATOR.ExtensionManifest::FILENAME, json_encode($manifest, JSON_PRETTY_PRINT | JSON_UNESCAPED_SLASHES | JSON_UNESCAPED_UNICODE)."\n");
        $this->prune($root, $icon);

        return $root;
    }

    /** @throws InvalidExtensionException */
    private function readStylesheet(string $root, string $relative): string
    {
        $normalized = str_replace('\\', '/', $relative);
        $segments = array_values(array_filter(explode('/', $normalized), fn (string $segment): bool => $segment !== '' && $segment !== '.'));
        throw_if($segments === [] || in_array('..', $segments, true) || str_contains($relative, "\0") || str_starts_with($normalized, '/'), InvalidExtensionException::class, "The Blueprint stylesheet path \"{$relative}\" is not inside the package.");

        $path = $root.DIRECTORY_SEPARATOR.implode(DIRECTORY_SEPARATOR, $segments);
        $realRoot = realpath($root);
        $realPath = realpath($path);
        throw_if($realPath === false || $realRoot === false || ! is_file($realPath) || ! str_starts_with($realPath, $realRoot.DIRECTORY_SEPARATOR), InvalidExtensionException::class, "The Blueprint stylesheet \"{$relative}\" was not found in the package.");
        throw_if(filesize($realPath) > self::MAX_CSS_BYTES, InvalidExtensionException::class, 'The Blueprint stylesheet is larger than '.(self::MAX_CSS_BYTES / 1024 / 1024).' MiB.');

        return str_replace(["\r\n", "\r"], "\n", File::get($realPath));
    }

    private function stylesheet(string $css, string $name, string $identifier, ?string $author): string
    {
        // Imports would load files from outside the theme; a theme's stylesheet is self-contained.
        $css = preg_replace('/@import\b[^;]*;/i', '/* @import removed by the GodPanel importer */', $css) ?? $css;

        $source = str_replace('*/', '* /', sprintf('%s (%s)%s', $name, $identifier, $author === null ? '' : ' by '.$author));
        $out = "/* Imported from the Blueprint theme {$source}. Only its dashboard stylesheet is used. */\n\n".mb_rtrim($css)."\n";

        $lines = [];
        foreach (self::TOKEN_MAP as $token => $variable) {
            if (preg_match('/'.preg_quote($variable, '/').'\s*:/', $css) === 1) {
                $lines[] = "    {$token}: var({$variable});";
            }
        }

        if ($lines !== []) {
            $out .= "\n/* GodPanel: carry the theme's own colors over to the panel's tokens. */\n.dark {\n".implode("\n", $lines)."\n}\n";
        }

        return $out;
    }

    /** A Blueprint identifier as an extension id: lowercase letters, digits and dashes, starting with a letter. */
    private function identifier(string $identifier): string
    {
        $id = mb_trim(preg_replace('/[^a-z0-9]+/', '-', Str::lower($identifier)) ?? '', '-');
        if ($id === '' || preg_match('/^[a-z]/', $id) !== 1) {
            $id = 'bp-'.$id;
        }

        $id = mb_rtrim(mb_substr($id, 0, 48), '-');
        if (in_array($id, ExtensionManifest::RESERVED_IDS, true)) {
            $id = mb_substr($id, 0, 42).'-theme';
        }

        throw_unless(preg_match(ExtensionManifest::ID_REGEX, $id) === 1, InvalidExtensionException::class, "The Blueprint identifier \"{$identifier}\" cannot be turned into a theme id.");

        return $id;
    }

    private function version(?string $version): string
    {
        return $version !== null && preg_match('/\d+\.\d+\.\d+/', $version, $matches) === 1 ? $matches[0] : '1.0.0';
    }

    /** The package-relative icon image when the package ships one the manifest accepts. */
    private function icon(string $root, ?string $icon): ?string
    {
        if ($icon === null) {
            return null;
        }

        $icon = ltrim(str_replace('\\', '/', $icon), './');
        if (preg_match(ExtensionManifest::ICON_FILE_REGEX, $icon) !== 1 || str_contains($icon, '..') || ! is_file($root.DIRECTORY_SEPARATOR.str_replace('/', DIRECTORY_SEPARATOR, $icon))) {
            return null;
        }

        return $icon;
    }

    /** Drops what the panel has no use for (Blueprint's PHP, views and admin styles) from the package. */
    private function prune(string $root, ?string $icon): void
    {
        $keep = self::KEEP;
        if ($icon !== null) {
            $keep[] = explode('/', $icon)[0];
        }

        foreach (scandir($root) ?: [] as $entry) {
            if ($entry === '.' || $entry === '..' || in_array($entry, $keep, true)) {
                continue;
            }

            $path = $root.DIRECTORY_SEPARATOR.$entry;
            if (is_dir($path) && ! is_link($path)) {
                File::deleteDirectory($path);
            } else {
                File::delete($path);
            }
        }
    }

    private function text(mixed $value): ?string
    {
        if (! is_string($value) && ! is_int($value) && ! is_float($value)) {
            return null;
        }

        $value = mb_trim((string) $value);

        return $value === '' ? null : $value;
    }
}
