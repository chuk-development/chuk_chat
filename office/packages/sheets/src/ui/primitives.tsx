/** Small shadcn-style building blocks (Tailwind tokens from DESIGN.md). */
import type { LucideIcon } from 'lucide-react';
import { Check } from 'lucide-react';
import type { ComponentProps, ReactNode } from 'react';

export function cn(...parts: (string | false | null | undefined)[]): string {
  return parts.filter(Boolean).join(' ');
}

interface IconButtonProps extends Omit<ComponentProps<'button'>, 'children'> {
  icon: LucideIcon;
  label: string;
  size?: number;
  iconSize?: number;
  active?: boolean;
}

/** Ghost icon button: the icon sits centered in a flex box. */
export function IconButton({ icon: Icon, label, size = 28, iconSize = 16, active, className, ...rest }: IconButtonProps) {
  return (
    <button
      type="button"
      aria-label={label}
      title={label}
      aria-pressed={active}
      className={cn(
        'inline-flex shrink-0 items-center justify-center rounded-sm text-foreground transition-colors outline-none hover:bg-accent focus-visible:ring-2 focus-visible:ring-ring/50 disabled:opacity-40 disabled:pointer-events-none',
        active && 'bg-accent',
        className,
      )}
      style={{ width: size, height: size }}
      {...rest}
    >
      <Icon style={{ width: iconSize, height: iconSize }} strokeWidth={1.75} />
    </button>
  );
}

export function Button({ variant = 'outline', size = 'sm', className, ...rest }: ComponentProps<'button'> & { variant?: 'primary' | 'outline' | 'ghost'; size?: 'sm' | 'xs' }) {
  return (
    <button
      type="button"
      className={cn(
        'inline-flex items-center justify-center gap-1.5 rounded-md font-medium whitespace-nowrap transition-colors outline-none focus-visible:ring-2 focus-visible:ring-ring/50 disabled:opacity-50 disabled:pointer-events-none',
        size === 'sm' ? 'h-8 px-3 text-[13px]' : 'h-7 px-2.5 text-xs',
        variant === 'primary' && 'bg-primary text-primary-foreground hover:bg-primary/90',
        variant === 'outline' && 'border bg-background hover:bg-accent',
        variant === 'ghost' && 'hover:bg-accent',
        className,
      )}
      {...rest}
    />
  );
}

export function Input({ className, ...rest }: ComponentProps<'input'>) {
  return (
    <input
      className={cn('h-8 w-full rounded-md border bg-background px-2.5 text-[13px] outline-none placeholder:text-muted-foreground focus-visible:ring-2 focus-visible:ring-ring/50', className)}
      {...rest}
    />
  );
}

export function CheckRow({ checked, onChange, children }: { checked: boolean; onChange: (v: boolean) => void; children: ReactNode }) {
  return (
    <label className="flex h-7 cursor-pointer items-center gap-2 rounded-sm px-1.5 text-[13px] hover:bg-accent">
      <span
        role="checkbox"
        aria-checked={checked}
        tabIndex={0}
        onKeyDown={(e) => { if (e.key === ' ') { e.preventDefault(); onChange(!checked); } }}
        onClick={(e) => { e.preventDefault(); onChange(!checked); }}
        className={cn('flex size-4 shrink-0 items-center justify-center rounded-[4px] border', checked && 'border-primary bg-primary text-primary-foreground')}
      >
        {checked && <Check style={{ width: 12, height: 12 }} strokeWidth={2.5} />}
      </span>
      <span className="min-w-0 truncate" onClick={(e) => { e.preventDefault(); onChange(!checked); }}>{children}</span>
    </label>
  );
}

export function MenuItem({ icon: Icon, children, onClick, danger, shortcut, disabled }: { icon?: LucideIcon; children: ReactNode; onClick: () => void; danger?: boolean; shortcut?: string; disabled?: boolean }) {
  return (
    <button
      type="button"
      role="menuitem"
      disabled={disabled}
      onMouseDown={(e) => e.preventDefault()}
      onClick={onClick}
      className={cn('flex h-8 w-full items-center gap-2 rounded-sm px-2 text-left text-[13px] outline-none hover:bg-accent disabled:opacity-40', danger && 'text-destructive')}
    >
      <span className="flex size-4 shrink-0 items-center justify-center">{Icon && <Icon style={{ width: 15, height: 15 }} strokeWidth={1.75} />}</span>
      <span className="flex-1">{children}</span>
      {shortcut && <span className="text-xs text-muted-foreground">{shortcut}</span>}
    </button>
  );
}

export function MenuSeparator() {
  return <div className="-mx-1 my-1 h-px bg-border" />;
}

export function Popover({ x, y, children, className, width }: { x: number; y: number; children: ReactNode; className?: string; width?: number }) {
  return (
    <div
      role="menu"
      className={cn('absolute z-30 rounded-md border bg-popover p-1 text-popover-foreground shadow-sm', className)}
      style={{ left: x, top: y, width }}
      onMouseDown={(e) => e.stopPropagation()}
    >
      {children}
    </div>
  );
}
