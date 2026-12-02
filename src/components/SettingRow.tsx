import type { ReactNode } from "react";
import { Switch } from "@heroui/react";

export function SettingRow({
  title,
  description,
  children,
}: {
  title: string;
  description?: string;
  children: ReactNode;
}) {
  return (
    <div className="sg-row">
      <div className="min-w-0 flex-1">
        <div className="text-[13px] font-medium text-[var(--foreground)]">{title}</div>
        {description && (
          <div className="mt-0.5 text-[12px] leading-snug text-[var(--muted)]">{description}</div>
        )}
      </div>
      <div className="shrink-0">{children}</div>
    </div>
  );
}

export function ToggleSwitch({
  isSelected,
  onChange,
  isDisabled,
  ariaLabel,
}: {
  isSelected: boolean;
  onChange: (value: boolean) => void;
  isDisabled?: boolean;
  ariaLabel: string;
}) {
  return (
    <Switch
      isSelected={isSelected}
      onChange={onChange}
      isDisabled={isDisabled}
      aria-label={ariaLabel}
    >
      <Switch.Control>
        <Switch.Thumb />
      </Switch.Control>
    </Switch>
  );
}

export function SliderRow({
  title,
  description,
  value,
  valueLabel,
  min,
  max,
  step,
  disabled,
  onChange,
}: {
  title: string;
  description?: string;
  value: number;
  valueLabel: string;
  min: number;
  max: number;
  step: number;
  disabled?: boolean;
  onChange: (value: number) => void;
}) {
  return (
    <div className="sg-row flex-col items-stretch gap-2.5">
      <div className="flex items-center justify-between gap-3">
        <div className="min-w-0">
          <div className="text-[13px] font-medium text-[var(--foreground)]">{title}</div>
          {description && (
            <div className="mt-0.5 text-[12px] leading-snug text-[var(--muted)]">{description}</div>
          )}
        </div>
        <span className="sg-mono shrink-0 rounded-md bg-[var(--default)] px-2 py-0.5 text-[12px] font-medium">
          {valueLabel}
        </span>
      </div>
      <input
        type="range"
        className="sg-range"
        min={min}
        max={max}
        step={step}
        value={value}
        disabled={disabled}
        onChange={(e) => onChange(Number(e.target.value))}
      />
    </div>
  );
}
