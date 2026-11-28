import { useEffect, useRef } from 'react';
import { createPortal } from 'react-dom';

interface MobileActionsPopoverProps {
  anchor: HTMLElement | null;
  onClose: () => void;
  children: React.ReactNode;
}

export default function MobileActionsPopover({ anchor, onClose, children }: MobileActionsPopoverProps) {
  const ref = useRef<HTMLDivElement | null>(null);

  useEffect(() => {
    const handlePointerDown = (event: PointerEvent) => {
      const target = event.target as Node;
      if (ref.current?.contains(target) || anchor?.contains(target)) return;
      onClose();
    };
    window.addEventListener('pointerdown', handlePointerDown, true);
    return () => window.removeEventListener('pointerdown', handlePointerDown, true);
  }, [anchor, onClose]);

  const rect = anchor?.getBoundingClientRect();
  const style = rect
    ? { position: 'fixed' as const, top: rect.bottom + 6, right: Math.max(8, window.innerWidth - rect.right) }
    : { position: 'fixed' as const, top: 96, right: 8 };

  return createPortal(
    <div ref={ref} className="z-[9999] overflow-hidden rounded-full bg-bg-secondary shadow-2xl" style={style}>
      {children}
    </div>,
    document.body,
  );
}
