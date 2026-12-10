import type { CapitalKind } from '../../utils/capitalSocios';

export const kindBadgeClasses: Record<CapitalKind, string> = {
  CONTRATO: 'bg-emerald-500/10 text-emerald-600 dark:text-emerald-400 border-emerald-500/20',
  DIVIDENDO: 'bg-teal-500/10 text-teal-600 dark:text-teal-400 border-teal-500/20',
  INTERES: 'bg-indigo-500/10 text-indigo-600 dark:text-indigo-400 border-indigo-500/20',
  LIQUIDACION: 'bg-sky-500/10 text-sky-600 dark:text-sky-400 border-sky-500/20',
  ADELANTO: 'bg-amber-500/10 text-amber-600 dark:text-amber-400 border-amber-500/20',
  RETIRO: 'bg-rose-500/10 text-rose-600 dark:text-rose-400 border-rose-500/20',
};
