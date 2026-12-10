import React from 'react';
import { Link } from 'react-router-dom';
import { RecordDialog } from '../modals/RecordDialog';
import { CapitalAccount } from './CapitalAccount';
import { CapitalReceipts } from './CapitalReceipts';
import { kindBadgeClasses } from './capitalStyles';
import { capitalLabels, type CapitalMovement, type CapitalPerson } from '../../utils/capitalSocios';
import { formatCOP, formatCurrency, formatDate, formatRate } from '../../utils/formatters';

export function CapitalMovementDetail({ row, person, contract, onClose, onEdit, onAttach }: {
  row: CapitalMovement; person?: CapitalPerson; contract?: CapitalMovement;
  onClose: () => void; onEdit?: () => void; onAttach?: (append: boolean) => void;
}) {
  return <RecordDialog wide title="Detalle del movimiento" description={row.codigo} icon="ri-safe-line" onClose={onClose}>
    <div className="space-y-5">
      <div className="flex flex-wrap items-center justify-between gap-4 rounded-2xl border border-border bg-muted/30 p-4">
        <div><span className={'inline-flex rounded-md border px-2 py-1 text-xs font-semibold ' + kindBadgeClasses[row.tipo]}>{capitalLabels[row.tipo]}</span>
          <p className="mt-3 text-2xl font-bold tabular-nums">{formatCOP(row.monto_cop)}</p>
          {row.medio === 'USDT' && <p className="mt-1 text-xs text-muted-foreground">{formatCurrency(row.monto, 'USDT')} · Tasa {formatRate(row.tasa)} COP</p>}
        </div>
        <div className="text-sm"><p className="font-mono font-semibold">{row.codigo}</p><p className="mt-1 text-muted-foreground">{formatDate(row.fecha)}</p></div>
      </div>
      <dl className="grid gap-4 sm:grid-cols-2">
        <div className="min-w-0"><dt className="mb-2 text-xs text-muted-foreground">Socio / Inversionista</dt>
          <dd>{person ? <Link to={'/socios-inversionistas/' + person.id} className="break-words text-sm font-semibold text-primary hover:underline">{person.nombre}</Link> : '—'}
            <span className="mt-1 block text-xs text-muted-foreground">{person?.tipo === 'SOCIO' ? 'Socio' : person ? 'Inversionista' : ''}</span>
          </dd></div>
        <div><dt className="mb-2 text-xs text-muted-foreground">{row.tipo === 'CONTRATO' ? 'Destino del aporte' : 'Medio / Cuenta'}</dt><dd><CapitalAccount row={row} /></dd></div>
        <div><dt className="mb-2 text-xs text-muted-foreground">Creado por</dt><dd className="break-words text-sm font-medium">{row.created_by_name || 'Sin registro'}</dd></div>
        {(contract || row.tipo === 'INTERES') && <div><dt className="mb-2 text-xs text-muted-foreground">{contract ? 'Contrato relacionado' : 'Interés'}</dt>
          <dd className="text-sm">{contract ? contract.codigo + ' · ' + formatDate(contract.fecha) : row.medio ? 'Pagado' : 'Acreditado al saldo'}</dd></div>}
      </dl>
      <section className="rounded-xl border border-border p-4"><h3 className="mb-2 text-sm font-semibold">Comentarios / Condiciones</h3>
        <p className="whitespace-pre-wrap break-words text-sm leading-relaxed text-muted-foreground">{row.condiciones?.trim() || 'Sin comentarios ni condiciones registrados.'}</p>
      </section>
      <section className="rounded-xl border border-border p-4"><h3 className="mb-3 flex items-center gap-2 text-sm font-semibold"><i className="ri-attachment-2 text-primary" aria-hidden="true" /> Comprobantes</h3>
        <CapitalReceipts row={row} personName={person?.nombre} onAttach={onAttach} expanded />
      </section>
      {onEdit && <div className="flex justify-end border-t border-border pt-4"><button type="button" onClick={onEdit}
        className="inline-flex min-h-10 items-center gap-2 rounded-xl border border-border px-3 py-2 text-sm font-semibold hover:bg-muted"><i className="ri-edit-line" aria-hidden="true" /> Editar movimiento</button></div>}
    </div>
  </RecordDialog>;
}
