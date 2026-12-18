<?php

declare(strict_types=1);

namespace Pterodactyl\Http\Requests\Api\Admin\Extensions;

use Illuminate\Http\UploadedFile;
use Pterodactyl\Enum\Permissions;
use Pterodactyl\Http\Requests\Api\Admin\AdminApiRequest;
use UnexpectedValueException;

class InstallExtensionRequest extends AdminApiRequest
{
    public function permissions(): array
    {
        return [Permissions::AdminExtensionsInstall];
    }

    /**
     * @return ValidationRules
     */
    public function rules(): array
    {
        return [
            'package' => ['required_without:url', 'nullable', 'file', 'max:51200'],
            'url' => ['required_without:package', 'nullable', 'string', 'max:2048', 'url:https'],
            'enable' => ['sometimes', 'boolean'],
            'replace' => ['sometimes', 'boolean'],
        ];
    }

    public function attributes(): array
    {
        return [
            'package' => 'extension package',
            'url' => 'extension link',
        ];
    }

    /**
     * @return array{package: UploadedFile|null, url: string|null, enable: bool, replace: bool}
     */
    public function payload(): array
    {
        $package = $this->file('package');
        $url = $this->input('url');
        $url = is_string($url) && mb_trim($url) !== '' ? mb_trim($url) : null;
        throw_unless($package instanceof UploadedFile || $url !== null, UnexpectedValueException::class, 'Expected an uploaded extension package or a link.');

        return [
            'package' => $package instanceof UploadedFile ? $package : null,
            'url' => $package instanceof UploadedFile ? null : $url,
            'enable' => $this->boolean('enable', false),
            'replace' => $this->boolean('replace', false),
        ];
    }

    /**
     * {@inheritdoc}
     */
    protected function prepareForValidation(): void
    {
        foreach (['enable', 'replace'] as $key) {
            if (! $this->has($key)) {
                continue;
            }

            $value = filter_var($this->input($key), FILTER_VALIDATE_BOOL, FILTER_NULL_ON_FAILURE);
            if ($value !== null) {
                $this->merge([$key => $value]);
            }
        }
    }
}
