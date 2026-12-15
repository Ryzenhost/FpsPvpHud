export default function PterodactylMark({ className }: { className?: string }) {
    return (
        <svg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 120 120' role='img' aria-label='GodPanel' className={className}>
            <path className='fill-primary' d='M60 6 108 33v54L60 114 12 87V33z' opacity='0.25' />
            <path className='fill-primary' d='M60 18 98 40v40L60 102 22 80V40z' />
            <path fill='#fff' d='M60 34 82 47v26L60 86 38 73V47zm0 12-11 6v12l11 6 11-6V52z' />
        </svg>
    );
}
