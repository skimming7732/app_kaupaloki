import React from 'react';
import { Link } from 'react-router-dom';
import { CreatedByCell } from '../common/CreatedByCell';
import { PaginatedRows } from '../common/PaginatedRows';
import { CapitalAccount } from './CapitalAccount';
import { CapitalReceipts } from './CapitalReceipts';
import { kindBadgeClasses } from './capitalStyles';
import { capitalLabels, type CapitalMovement, type CapitalPerson } from '../../utils/capitalSocios';
import { formatCOP, formatCurrency, formatDate } from '../../utils/formatters';

const headings = ['Fecha / Código', 'Socio / Inversionista', 'Categoría', 'Monto', 'Medio / Cuenta', 'Comprobante', 'Comentarios', 'Creado por', 'Acciones'];

export function CapitalMovementsTable({ rows, people, loading, resetKey, onDetail, onEdit, onAttach }: {
  rows: CapitalMovement[]; people: Map<string, CapitalPerson>; loading: boolean; resetKey: string;
  onDetail: (row: CapitalMovement) => void; onEdit?: (row: CapitalMovement) => void; onAttach?: (row: CapitalMovement, append: boolean) => void;
}) {
  return <div className="overflow-x-auto rounded-2xl border border-border bg-card shadow-sm">
    <table className="w-full text-left text-xs">
      <thead className="border-b border-border bg-muted/40 text-muted-foreground">
        <tr>{headings.map(name => <th key={name} scope="col" className={'whitespace-nowrap px-4 py-3 font-semibold ' + (name === 'Monto' ? 'text-right' : name === 'Comprobante' || name === 'Acciones' ? 'text-center' : '')}>{name}</th>)}</tr>
      </thead>
      <tbody className="divide-y divide-border">
        <PaginatedRows rows={rows} pageSize={100} columns={headings.length} resetKey={resetKey}>{row => {
          const person = people.get(row.socio_id);
          return <tr key={row.id} className="transition-colors hover:bg-muted/30">
            <td className="whitespace-nowrap px-4 py-3 tabular-nums"><span className="block font-semibold">{formatDate(row.fecha)}</span><span className="mt-0.5 block font-mono text-[11px] text-muted-foreground">{row.codigo || '—'}</span></td>
            <td className="px-4 py-3">
              {person ? <Link to={'/socios-inversionistas/' + person.id} className="font-semibold text-primary hover:underline">{person.nombre}</Link> : '—'}
              <span className="mt-0.5 block text-[11px] text-muted-foreground">{person ? person.tipo === 'SOCIO' ? 'Socio' : 'Inversionista' : 'Sin registro'}</span>
            </td>
            <td className="whitespace-nowrap px-4 py-3"><span className={'inline-flex items-center rounded-md border px-2 py-0.5 text-[11px] font-semibold ' + kindBadgeClasses[row.tipo]}>
              {row.tipo === 'INTERES' ? row.medio ? 'Interés (Pagado)' : 'Interés (Al saldo)' : capitalLabels[row.tipo]}
            </span></td>
            <td className="whitespace-nowrap px-4 py-3 text-right font-semibold tabular-nums">{formatCOP(row.monto_cop)}
              {row.medio === 'USDT' && <span className="mt-0.5 block text-[11px] font-normal text-muted-foreground">{formatCurrency(row.monto, 'USDT')}</span>}
            </td>
            <td className="py-2 px-2.5 whitespace-nowrap"><CapitalAccount row={row} /></td>
            <td className="py-2 px-2 text-center whitespace-nowrap"><CapitalReceipts row={row} personName={person?.nombre} onAttach={onAttach ? append => onAttach(row, append) : undefined} /></td>
            <td className="px-4 py-3 text-muted-foreground"><span className="line-clamp-2 min-w-40 max-w-64 whitespace-pre-wrap break-words" title={row.condiciones || undefined}>{row.condiciones?.trim() || '—'}</span></td>
            <CreatedByCell name={row.created_by_name} createdBy={row.created_by} />
            <td className="whitespace-nowrap px-4 py-3 text-center"><div className="inline-flex items-center gap-1.5">
              <button type="button" onClick={() => onDetail(row)} title="Ver detalle" aria-label={'Ver detalle de ' + row.codigo}
                className="inline-flex size-9 items-center justify-center rounded-lg border border-border text-base transition-colors hover:bg-muted"><i className="ri-eye-line" aria-hidden="true" /></button>
              {onEdit && <button type="button" onClick={() => onEdit(row)} title="Editar" aria-label={'Editar ' + row.codigo}
                className="inline-flex size-9 items-center justify-center rounded-lg border border-border text-base transition-colors hover:bg-muted"><i className="ri-edit-line" aria-hidden="true" /></button>}
            </div></td>
          </tr>;
        }}</PaginatedRows>
        {!rows.length && <tr><td colSpan={headings.length} className="p-7 text-center text-muted-foreground">{loading ? 'Cargando movimientos…' : 'Todavía no hay movimientos registrados.'}</td></tr>}
      </tbody>
    </table>
  </div>;
}
