import React, { useState } from 'react';
import { useData } from '../../context/DataContext';
import { CreatedByCell } from '../common/CreatedByCell';
import { PaginatedRows } from '../common/PaginatedRows';
import { ReceiptThumbnail } from '../common/ReceiptThumbnail';
import { ReceiptLightboxModal } from '../modals/ReceiptLightboxModal';
import { kindBadgeClasses } from './capitalStyles';
import { accountLabel } from '../modals/AccountSelect';
import { capitalLabels, type CapitalMovement, type CapitalPerson } from '../../utils/capitalSocios';
import { formatCOP, formatCurrency, formatDate } from '../../utils/formatters';

const headings = ['Fecha', 'Código', 'Socio / Inversionista', 'Categoría', 'Monto', 'Medio / Cuenta', 'Comprobante', 'Creado por', 'Acciones'];

export function CapitalProposalTable({ rows, people, loading, resetKey, onDetail, onEdit }: {
  rows: CapitalMovement[];
  people: Map<string, CapitalPerson>;
  loading: boolean;
  resetKey: string;
  onDetail: (row: CapitalMovement) => void;
  onEdit: (row: CapitalMovement) => void;
}) {
  const { data } = useData();
  const [receiptIndex, setReceiptIndex] = useState<number | null>(null);
  const mockReceiptUrl = new URL('/mock-capital-receipt.svg', window.location.origin).href;
  const receipts = rows.map(row => ({
    id: row.id, codigo: row.codigo + ' · EJEMPLO',
    clienteNombre: people.get(row.socio_id)?.nombre || '—',
    monto: row.monto_cop, comprobanteUrl: mockReceiptUrl,
  }));
  const accounts = [...data.activosLiquidos, ...data.activosDigitales];
  const category = (row: CapitalMovement) => row.tipo === 'INTERES'
    ? (row.medio ? 'Interés (Pagado)' : 'Interés (Al saldo)') : capitalLabels[row.tipo];
  const account = (row: CapitalMovement) => {
    const found = accounts.find(item => item.id === (row.cuenta_liquida_id || row.cuenta_digital_id));
    return found ? accountLabel(found) : row.medio ? 'Cuenta no disponible' : 'Sin movimiento de fondos';
  };

  return <>
    <div className="overflow-x-auto rounded-2xl border border-border bg-card shadow-sm">
      <table className="w-full text-left text-xs">
        <thead className="border-b border-border bg-muted/40 text-muted-foreground">
          <tr>{headings.map(name => <th key={name} scope="col"
            className={'whitespace-nowrap px-4 py-3 font-semibold ' + (name === 'Monto' ? 'text-right' : name === 'Comprobante' || name === 'Acciones' ? 'text-center' : '')}>{name}</th>)}</tr>
        </thead>
        <tbody className="divide-y divide-border">
          <PaginatedRows rows={rows} pageSize={100} columns={headings.length} resetKey={resetKey}>{row => {
            const person = people.get(row.socio_id);
            return <tr key={row.id} className="transition-colors hover:bg-muted/30">
              <td className="whitespace-nowrap px-4 py-3 tabular-nums">{formatDate(row.fecha)}</td>
              <td className="whitespace-nowrap px-4 py-3 font-mono text-muted-foreground">{row.codigo || '—'}</td>
              <td className="px-4 py-3">
                <button type="button" onClick={() => onDetail(row)} className="text-left font-semibold text-primary hover:underline">{person?.nombre || '—'}</button>
                <span className="mt-0.5 block text-[11px] text-muted-foreground">{person ? person.tipo === 'SOCIO' ? 'Socio' : 'Inversionista' : 'Sin registro'}</span>
              </td>
              <td className="whitespace-nowrap px-4 py-3">
                <span className={'inline-flex items-center rounded-md border px-2 py-0.5 text-[11px] font-semibold ' + kindBadgeClasses[row.tipo]}>{category(row)}</span>
              </td>
              <td className="whitespace-nowrap px-4 py-3 text-right font-semibold tabular-nums">
                {formatCOP(row.monto_cop)}
                {row.medio === 'USDT' && <span className="mt-0.5 block text-[11px] font-normal text-muted-foreground">{formatCurrency(row.monto, 'USDT')}</span>}
              </td>
              <td className="px-4 py-3">
                <span className="whitespace-nowrap font-medium">{row.medio === 'EFECTIVO' ? 'Efectivo' : row.medio === 'CUENTA' ? 'Cuenta' : row.medio === 'USDT' ? 'USDT' : '—'}</span>
                <span className="mt-0.5 block min-w-32 text-[11px] text-muted-foreground">{account(row)}</span>
              </td>
              <td className="px-4 py-2 text-center">
                <div className="flex h-10 items-center justify-center gap-1.5">
                  <button type="button" onClick={() => setReceiptIndex(rows.findIndex(item => item.id === row.id))} aria-label={'Ver comprobante de ejemplo de ' + row.codigo}
                    title="Ver comprobante de ejemplo en formato 9:16" className="group relative h-10 w-6 shrink-0 overflow-hidden rounded-md border border-border/80 bg-muted shadow-xs transition-all hover:ring-2 hover:ring-primary" style={{ aspectRatio: '9/16' }}>
                    <ReceiptThumbnail receipt={mockReceiptUrl} />
                    <span className="absolute inset-0 flex items-center justify-center bg-black/35 text-[10px] text-white opacity-0 transition-opacity group-hover:opacity-100"><i className="ri-zoom-in-line" aria-hidden="true" /></span>
                  </button>
                  <span className="text-[10px] text-muted-foreground">Ejemplo</span>
                </div>
              </td>
              <CreatedByCell name={row.created_by_name} createdBy={row.created_by} />
              <td className="whitespace-nowrap px-4 py-3 text-center">
                <div className="inline-flex items-center gap-1.5">
                  <button type="button" onClick={() => onDetail(row)} title="Ver detalle" aria-label={'Ver detalle de ' + row.codigo}
                    className="inline-flex size-9 items-center justify-center rounded-lg border border-border text-base transition-colors hover:bg-muted">
                    <i className="ri-eye-line" aria-hidden="true" />
                  </button>
                  <button type="button" onClick={() => onEdit(row)} title="Editar" aria-label={'Editar ' + row.codigo}
                    className="inline-flex size-9 items-center justify-center rounded-lg border border-border text-base transition-colors hover:bg-muted">
                    <i className="ri-edit-line" aria-hidden="true" />
                  </button>
                </div>
              </td>
            </tr>;
          }}</PaginatedRows>
          {!rows.length && <tr><td colSpan={headings.length} className="p-7 text-center text-muted-foreground">{loading ? 'Cargando movimientos…' : 'Todavía no hay movimientos registrados.'}</td></tr>}
        </tbody>
      </table>
    </div>
    {receiptIndex !== null && <ReceiptLightboxModal isOpen currentIndex={receiptIndex} items={receipts}
      onClose={() => setReceiptIndex(null)} onNavigate={setReceiptIndex} />}
  </>;
}
