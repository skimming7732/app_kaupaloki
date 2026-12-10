import React, { useState } from 'react';
import { useData } from '../../context/DataContext';
import { CreatedByCell } from '../common/CreatedByCell';
import { PaginatedRows } from '../common/PaginatedRows';
import { RecordDialog } from '../modals/RecordDialog';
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
  const [receipt, setReceipt] = useState<CapitalMovement>();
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
                <span className="inline-flex rounded-lg border border-primary/15 bg-primary/10 px-2 py-1 text-[11px] font-semibold text-primary">{category(row)}</span>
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
                <button type="button" onClick={() => setReceipt(row)} aria-label={'Ver comprobante de ejemplo de ' + row.codigo}
                  title="Comprobante de ejemplo" className="inline-flex items-center gap-2 rounded-lg border border-border px-2 py-1.5 text-muted-foreground transition-colors hover:border-primary/40 hover:bg-primary/5 hover:text-primary">
                  <span className="grid h-9 w-6 place-items-center rounded border border-primary/20 bg-primary/10 text-primary"><i className="ri-file-image-line" aria-hidden="true" /></span>
                  <span className="text-[11px] font-medium">Ejemplo</span>
                </button>
              </td>
              <CreatedByCell name={row.created_by_name} createdBy={row.created_by} />
              <td className="whitespace-nowrap px-4 py-3 text-center">
                <button type="button" onClick={() => onEdit(row)} className="inline-flex items-center gap-1.5 rounded-lg border border-border px-2.5 py-1.5 font-semibold transition-colors hover:bg-muted">
                  <i className="ri-edit-line" aria-hidden="true" /> Editar
                </button>
              </td>
            </tr>;
          }}</PaginatedRows>
          {!rows.length && <tr><td colSpan={headings.length} className="p-7 text-center text-muted-foreground">{loading ? 'Cargando movimientos…' : 'Todavía no hay movimientos registrados.'}</td></tr>}
        </tbody>
      </table>
    </div>
    {receipt && <RecordDialog title="Comprobante de ejemplo" description="Propuesta visual · Este ejemplo no es un comprobante real." icon="ri-file-image-line" onClose={() => setReceipt(undefined)}>
      <div className="mx-auto max-w-xs space-y-5 rounded-2xl border border-border bg-muted/30 p-6">
        <div className="flex items-center justify-between gap-3">
          <img src="/iso-type-blue.png" alt="Kaupaloki" className="h-9 w-9 dark:hidden" />
          <img src="/iso-type-white.png" alt="Kaupaloki" className="hidden h-9 w-9 dark:block" />
          <span className="rounded-full bg-primary/10 px-2.5 py-1 text-[10px] font-bold uppercase tracking-wider text-primary">Muestra</span>
        </div>
        <div className="border-b border-dashed border-border pb-5">
          <p className="text-xs text-muted-foreground">{category(receipt)}</p>
          <p className="mt-2 break-words text-2xl font-bold tabular-nums">{formatCOP(receipt.monto_cop)}</p>
        </div>
        <dl className="space-y-3 text-xs">
          {[
            ['Código', receipt.codigo || '—'], ['Fecha', formatDate(receipt.fecha)],
            ['Socio / Inversionista', people.get(receipt.socio_id)?.nombre || '—'], ['Medio / Cuenta', account(receipt)],
          ].map(([label, value]) => <div key={label}><dt className="text-muted-foreground">{label}</dt><dd className="mt-1 break-words font-semibold">{value}</dd></div>)}
        </dl>
        <p className="border-t border-dashed border-border pt-4 text-[11px] leading-relaxed text-muted-foreground">Espacio de muestra para la futura previsualización de imágenes o PDF.</p>
      </div>
    </RecordDialog>}
  </>;
}
