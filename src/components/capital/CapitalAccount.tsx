import React from 'react';
import { useData } from '../../context/DataContext';
import { AssetInstitutionLogo } from '../common/InstitutionLogo';
import { accountLabel } from '../modals/AccountSelect';
import type { CapitalMovement } from '../../utils/capitalSocios';

export function CapitalAccount({ row }: { row: CapitalMovement }) {
  const { data } = useData();
  const account = [...data.activosLiquidos, ...data.activosDigitales]
    .find(item => item.id === (row.cuenta_liquida_id || row.cuenta_digital_id));
  if (!row.medio) return <span className="text-xs text-muted-foreground">Sin movimiento de fondos</span>;
  const method = row.medio === 'EFECTIVO' ? 'Efectivo' : row.medio === 'CUENTA' ? 'Cuenta' : 'USDT';
  return <div className="flex min-w-36 items-center gap-2">
    <AssetInstitutionLogo institution={account?.institution} name={account?.institucion || method} sizeClass="size-8" />
    <div className="min-w-0">
      <span className="block break-words text-xs font-medium">{account ? accountLabel(account) : 'Cuenta no disponible'}</span>
      <span className="mt-0.5 block text-[11px] text-muted-foreground">{method}</span>
    </div>
  </div>;
}
