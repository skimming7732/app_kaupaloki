import React from 'react';
import { useData } from '../../context/DataContext';
import { AssetInstitutionLabel } from '../common/AssetInstitutionLabel';
import type { CapitalMovement } from '../../utils/capitalSocios';

export function CapitalAccount({ row }: { row: CapitalMovement }) {
  const { data } = useData();
  if (!row.medio) return <span className="text-[11px] text-muted-foreground">—</span>;
  return <AssetInstitutionLabel assets={[...data.activosLiquidos, ...data.activosDigitales]}
    assetId={row.cuenta_liquida_id || row.cuenta_digital_id || undefined} fallback="Cuenta no disponible" />;
}
