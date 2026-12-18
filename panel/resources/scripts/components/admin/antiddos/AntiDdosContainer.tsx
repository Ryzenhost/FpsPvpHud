import { useEffect, useState, type ReactNode } from 'react';
import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query';
import http, { httpErrorToHuman } from '@/api/http';
import AdminContentBlock from '@/components/admin/AdminContentBlock';
import Button from '@/components/elements/Button';
import Spinner from '@/components/elements/Spinner';
import { Alert } from '@/components/elements/alert';
import { ServerError } from '@/components/elements/ScreenBlock';

interface AntiDdosSettings {
    enabled: boolean;
    ports: string;
    tcp_rate: number;
    tcp_burst: number;
    max_connections: number;
    ban_minutes: number;
    udp_enabled: boolean;
    udp_rate: number;
    udp_burst: number;
    icmp_rate: number;
    syn_cookies: boolean;
    drop_invalid: boolean;
    whitelist: string[];
    blacklist: string[];
}

interface AntiDdosStatus {
    updated_at: number;
    applied_at: number | null;
    active: boolean;
    enabled: boolean;
    protected_ports: string;
    dropped: Record<string, { packets: number; bytes: number }>;
    banned: { ip: string; seconds_left: number }[];
    banned_total: number;
    error: string | null;
}

interface AntiDdosData {
    settings: AntiDdosSettings;
    status: AntiDdosStatus | null;
}

type Form = Omit<AntiDdosSettings, 'whitelist' | 'blacklist' | 'tcp_rate' | 'tcp_burst' | 'max_connections' | 'ban_minutes' | 'udp_rate' | 'udp_burst' | 'icmp_rate'> & {
    whitelist: string;
    blacklist: string;
    tcp_rate: string;
    tcp_burst: string;
    max_connections: string;
    ban_minutes: string;
    udp_rate: string;
    udp_burst: string;
    icmp_rate: string;
};

const QUERY_KEY = ['admin', 'anti-ddos'];
const fieldClass =
    'w-full rounded-sm border border-border bg-input px-3 py-2 text-sm text-foreground disabled:opacity-60';
const labelClass = 'mb-1 block text-sm font-medium text-foreground';
const hintClass = 'mt-1 text-xs text-muted-foreground';

const toForm = (settings: AntiDdosSettings): Form => ({
    ...settings,
    whitelist: settings.whitelist.join('\n'),
    blacklist: settings.blacklist.join('\n'),
    tcp_rate: String(settings.tcp_rate),
    tcp_burst: String(settings.tcp_burst),
    max_connections: String(settings.max_connections),
    ban_minutes: String(settings.ban_minutes),
    udp_rate: String(settings.udp_rate),
    udp_burst: String(settings.udp_burst),
    icmp_rate: String(settings.icmp_rate),
});

const lines = (value: string) =>
    value
        .split(/[\n,]+/)
        .map((line) => line.trim())
        .filter(Boolean);

const toPayload = (form: Form) => ({
    enabled: form.enabled,
    ports: form.ports.trim(),
    tcp_rate: Number(form.tcp_rate),
    tcp_burst: Number(form.tcp_burst),
    max_connections: Number(form.max_connections),
    ban_minutes: Number(form.ban_minutes),
    udp_enabled: form.udp_enabled,
    udp_rate: Number(form.udp_rate),
    udp_burst: Number(form.udp_burst),
    icmp_rate: Number(form.icmp_rate),
    syn_cookies: form.syn_cookies,
    drop_invalid: form.drop_invalid,
    whitelist: lines(form.whitelist),
    blacklist: lines(form.blacklist),
});

const fetchAntiDdos = async (): Promise<AntiDdosData> => (await http.get('/api/admin/anti-ddos')).data.data;

const dropLabels: Record<string, string> = {
    blacklist: 'Blocked addresses',
    banned: 'Temporarily banned addresses',
    invalid: 'Invalid packets',
    'tcp-flood': 'Connection floods (TCP)',
    'conn-limit': 'Too many connections',
    'udp-flood': 'UDP floods',
    icmp: 'Ping floods',
};

function Field({ label, hint, children }: { label: string; hint?: string; children: ReactNode }) {
    return (
        <div>
            <label className={labelClass}>{label}</label>
            {children}
            {hint && <p className={hintClass}>{hint}</p>}
        </div>
    );
}

function Toggle({
    label,
    hint,
    checked,
    onChange,
}: {
    label: string;
    hint?: string;
    checked: boolean;
    onChange: (value: boolean) => void;
}) {
    return (
        <label className='flex cursor-pointer items-start gap-3'>
            <input
                type='checkbox'
                className='mt-1 h-4 w-4'
                checked={checked}
                onChange={(event) => onChange(event.currentTarget.checked)}
            />
            <span>
                <span className='block text-sm font-medium text-foreground'>{label}</span>
                {hint && <span className={hintClass}>{hint}</span>}
            </span>
        </label>
    );
}

function Section({ title, description, children }: { title: string; description?: string; children: ReactNode }) {
    return (
        <section className='mb-4 rounded-sm border border-border bg-card p-4'>
            <h2 className='text-base font-semibold text-foreground'>{title}</h2>
            {description && <p className='mt-0.5 mb-3 text-xs text-muted-foreground'>{description}</p>}
            <div className='mt-3 grid gap-4 sm:grid-cols-2'>{children}</div>
        </section>
    );
}

function StatusCard({ status, onFlush, flushing }: { status: AntiDdosStatus | null; onFlush: () => void; flushing: boolean }) {
    if (status === null) {
        return (
            <Alert type='warning' className='mb-4'>
                The firewall helper is not installed on this machine, so these settings are only saved. Run{' '}
                <code>sudo bash install.sh</code> and choose <strong>6</strong> (Install Anti-DDoS).
            </Alert>
        );
    }

    const dropped = Object.entries(status.dropped).filter(([, value]) => value.packets > 0);

    return (
        <section className='mb-4 rounded-sm border border-border bg-card p-4'>
            <div className='flex flex-wrap items-center justify-between gap-2'>
                <h2 className='text-base font-semibold text-foreground'>Status</h2>
                <span
                    className={
                        'rounded-sm px-2 py-0.5 text-xs font-medium ' +
                        (status.active ? 'bg-success/15 text-success' : 'bg-warning/15 text-warning')
                    }
                >
                    {status.active ? 'Protecting ' + status.protected_ports : status.enabled ? 'Not loaded' : 'Disabled'}
                </span>
            </div>
            {status.error && (
                <Alert type='danger' className='mt-3'>
                    The firewall rejected the last settings: {status.error}
                </Alert>
            )}
            {status.applied_at && (
                <p className='mt-2 text-xs text-muted-foreground'>
                    Rules last applied {new Date(status.applied_at * 1000).toLocaleString()}.
                </p>
            )}
            <div className='mt-3 grid gap-2 sm:grid-cols-2'>
                {dropped.length === 0 ? (
                    <p className='text-sm text-muted-foreground'>No packets have been dropped yet.</p>
                ) : (
                    dropped.map(([key, value]) => (
                        <div key={key} className='flex justify-between rounded-sm bg-secondary px-3 py-2 text-sm'>
                            <span>{dropLabels[key] ?? key}</span>
                            <span className='font-mono'>{value.packets.toLocaleString()} packets</span>
                        </div>
                    ))
                )}
            </div>
            <div className='mt-4 flex flex-wrap items-center justify-between gap-2'>
                <h3 className='text-sm font-medium text-foreground'>Temporarily banned ({status.banned_total})</h3>
                <Button type='button' isSecondary disabled={flushing || status.banned_total === 0} onClick={onFlush}>
                    Clear bans
                </Button>
            </div>
            {status.banned.length > 0 && (
                <ul className='mt-2 grid gap-1 font-mono text-xs sm:grid-cols-2'>
                    {status.banned.map((entry) => (
                        <li key={entry.ip} className='flex justify-between rounded-sm bg-secondary px-3 py-1'>
                            <span>{entry.ip}</span>
                            <span>{Math.ceil(entry.seconds_left / 60)} min</span>
                        </li>
                    ))}
                </ul>
            )}
        </section>
    );
}

export default function AntiDdosContainer() {
    const queryClient = useQueryClient();
    const { data, error, refetch } = useQuery({ queryKey: QUERY_KEY, queryFn: fetchAntiDdos, refetchInterval: 15000 });
    const [form, setForm] = useState<Form | null>(null);
    const [message, setMessage] = useState<{ type: 'success' | 'danger'; text: string } | null>(null);

    useEffect(() => {
        if (data && form === null) {
            setForm(toForm(data.settings));
        }
    }, [data, form]);

    const save = useMutation({
        mutationFn: async (payload: ReturnType<typeof toPayload>) =>
            (await http.put('/api/admin/anti-ddos', payload)).data.data as AntiDdosData,
        onSuccess: (result) => {
            queryClient.setQueryData(QUERY_KEY, result);
            setForm(toForm(result.settings));
            setMessage({ type: 'success', text: 'Saved. The rules are applied within a few seconds.' });
        },
        onError: (failure) => setMessage({ type: 'danger', text: httpErrorToHuman(failure) }),
    });

    const flush = useMutation({
        mutationFn: async () => (await http.post('/api/admin/anti-ddos/flush')).data.data as AntiDdosData,
        onSuccess: (result) => {
            queryClient.setQueryData(QUERY_KEY, result);
            setMessage({ type: 'success', text: 'Bans cleared. The rules are re-applied within a few seconds.' });
        },
        onError: (failure) => setMessage({ type: 'danger', text: httpErrorToHuman(failure) }),
    });

    if (error) {
        return <ServerError message={httpErrorToHuman(error)} onRetry={() => refetch()} />;
    }

    const set = <K extends keyof Form>(key: K, value: Form[K]) => {
        setMessage(null);
        setForm((current) => (current ? { ...current, [key]: value } : current));
    };
    const number = (key: keyof Form, label: string, hint?: string) => (
        <Field label={label} hint={hint}>
            <input
                className={fieldClass}
                type='number'
                min={0}
                inputMode='numeric'
                value={form ? String(form[key]) : ''}
                onChange={(event) => set(key, event.currentTarget.value as never)}
            />
        </Field>
    );

    return (
        <AdminContentBlock
            title='Admin · Anti-DDoS'
            heading='Anti-DDoS'
            description='Rate limits and bans that protect the game ports of this machine from connection floods.'
        >
            {data && form ? (
                <>
                    <Alert type='info' className='mb-4'>
                        This filters floods that reach this machine. It cannot stop an attack larger than your network
                        link: for that, hide the address behind a tunnel (such as playit.gg) or a DDoS-protected
                        provider.
                    </Alert>
                    <StatusCard status={data.status} onFlush={() => flush.mutate()} flushing={flush.isPending} />
                    {message && (
                        <Alert type={message.type} className='mb-4'>
                            {message.text}
                        </Alert>
                    )}
                    <Section title='Protection'>
                        <Toggle
                            label='Enable anti-DDoS'
                            hint='Turn the rules on or off without losing the settings below.'
                            checked={form.enabled}
                            onChange={(value) => set('enabled', value)}
                        />
                        <Field
                            label='Protected ports'
                            hint='Game ports, comma separated; ranges allowed. Example: 25565-25575,19132'
                        >
                            <input
                                className={fieldClass}
                                value={form.ports}
                                onChange={(event) => set('ports', event.currentTarget.value)}
                            />
                        </Field>
                    </Section>
                    <Section
                        title='Connection limits (per IP address)'
                        description='Players behind one shared address (a school, a café) share these limits, so keep them generous.'
                    >
                        {number('tcp_rate', 'New connections per second', 'More than this, past the burst, is dropped.')}
                        {number('tcp_burst', 'Burst allowance', 'Connections allowed in a quick burst, such as a server restart.')}
                        {number('max_connections', 'Simultaneous connections', '0 turns this limit off.')}
                        {number('ban_minutes', 'Ban time (minutes)', 'How long an address that floods is blocked. 0 only drops the excess.')}
                    </Section>
                    <Section title='UDP and ping' description='UDP matters for Bedrock servers.'>
                        <Toggle
                            label='Limit UDP packets'
                            checked={form.udp_enabled}
                            onChange={(value) => set('udp_enabled', value)}
                        />
                        <div />
                        {number('udp_rate', 'UDP packets per second')}
                        {number('udp_burst', 'UDP burst allowance')}
                        {number('icmp_rate', 'Ping replies per second', '0 turns the ping limit off.')}
                    </Section>
                    <Section title='Hardening'>
                        <Toggle
                            label='SYN cookies'
                            hint='Keeps the machine answering real players during a SYN flood.'
                            checked={form.syn_cookies}
                            onChange={(value) => set('syn_cookies', value)}
                        />
                        <Toggle
                            label='Drop invalid packets'
                            hint='Malformed packets and port-scan probes aimed at the protected ports.'
                            checked={form.drop_invalid}
                            onChange={(value) => set('drop_invalid', value)}
                        />
                    </Section>
                    <Section
                        title='Address lists'
                        description='One address or network per line, for example 203.0.113.7 or 203.0.113.0/24.'
                    >
                        <Field label='Always allowed' hint='Never limited or banned (your own address, trusted proxies).'>
                            <textarea
                                className={fieldClass}
                                rows={5}
                                value={form.whitelist}
                                onChange={(event) => set('whitelist', event.currentTarget.value)}
                            />
                        </Field>
                        <Field label='Blocked' hint='Dropped on the protected ports.'>
                            <textarea
                                className={fieldClass}
                                rows={5}
                                value={form.blacklist}
                                onChange={(event) => set('blacklist', event.currentTarget.value)}
                            />
                        </Field>
                    </Section>
                    <div className='flex justify-end'>
                        <Button type='button' disabled={save.isPending} onClick={() => save.mutate(toPayload(form))}>
                            {save.isPending ? 'Saving…' : 'Save settings'}
                        </Button>
                    </div>
                </>
            ) : (
                <Spinner size='large' centered />
            )}
        </AdminContentBlock>
    );
}
