import React, { useState } from 'react';
import { ReceiptThumbnail } from '../common/ReceiptThumbnail';
import { ReceiptLightboxModal } from '../modals/ReceiptLightboxModal';
import type { CapitalMovement } from '../../utils/capitalSocios';

export function CapitalReceipts({ row, personName = '', onAttach, expanded = false }: {
  row: CapitalMovement; personName?: string; onAttach?: () => void; expanded?: boolean;
}) {
  const [index, setIndex] = useState<number | null>(null);
  const items = (row.comprobante_url || '').split(',').map(url => url.trim()).filter(Boolean).map((url, i) => ({
    id: row.id + ':' + i, codigo: row.codigo, clienteNombre: personName, monto: row.monto_cop, comprobanteUrl: url,
  }));
  return <>
    <div className={'flex items-center gap-1.5 ' + (expanded ? 'min-h-24 flex-wrap' : 'h-10 justify-center')}>
      {items.map((item, i) => <button key={item.id} type="button" onClick={() => setIndex(i)}
        aria-label={'Ver comprobante ' + (i + 1) + ' de ' + row.codigo} title="Ver comprobante en formato 9:16"
        className={'group relative shrink-0 overflow-hidden rounded-md border border-border/80 bg-muted shadow-xs transition-all hover:ring-2 hover:ring-primary ' + (expanded ? 'h-24 w-14' : 'h-10 w-6')}>
        <ReceiptThumbnail receipt={item.comprobanteUrl} />
        <span className="absolute inset-0 flex items-center justify-center bg-black/35 text-[10px] text-white opacity-0 transition-opacity group-hover:opacity-100"><i className="ri-zoom-in-line" aria-hidden="true" /></span>
      </button>)}
      {!items.length && <span className="text-xs text-muted-foreground">Sin comprobante</span>}
      {onAttach && <button type="button" onClick={onAttach} title={items.length ? 'Agregar comprobante' : 'Adjuntar comprobante'}
        aria-label={'Adjuntar comprobante a ' + row.codigo} className="inline-flex size-9 shrink-0 items-center justify-center rounded-lg text-base text-muted-foreground transition-colors hover:bg-muted hover:text-primary">
        <i className={items.length ? 'ri-add-line' : 'ri-upload-cloud-line'} aria-hidden="true" />
      </button>}
    </div>
    {index !== null && <ReceiptLightboxModal isOpen currentIndex={index} items={items} onClose={() => setIndex(null)} onNavigate={setIndex} />}
  </>;
}
