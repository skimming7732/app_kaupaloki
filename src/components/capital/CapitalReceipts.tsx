import React, { useState } from 'react';
import { ReceiptCell } from '../common/ReceiptCell';
import { ReceiptLightboxModal } from '../modals/ReceiptLightboxModal';
import type { CapitalMovement } from '../../utils/capitalSocios';

export function CapitalReceipts({ row, personName = '', onAttach, expanded = false }: {
  row: CapitalMovement; personName?: string; onAttach?: (append: boolean) => void; expanded?: boolean;
}) {
  const [index, setIndex] = useState<number | null>(null);
  const items = (row.comprobante_url || '').split(',').map(url => url.trim()).filter(Boolean).map((url, i) => ({
    id: row.id + ':' + i, codigo: row.codigo, clienteNombre: personName, monto: row.monto_cop, comprobanteUrl: url,
  }));
  return <>
    <ReceiptCell receipts={items.map(item => item.comprobanteUrl)} onOpen={setIndex} expanded={expanded}
      onUpload={onAttach ? () => onAttach(false) : undefined} onReplace={onAttach ? () => onAttach(false) : undefined}
      onAppend={onAttach ? () => onAttach(true) : undefined} />
    {index !== null && <ReceiptLightboxModal isOpen currentIndex={index} items={items} onClose={() => setIndex(null)} onNavigate={setIndex} />}
  </>;
}
