import React from 'react';
import { ReceiptThumbnail } from './ReceiptThumbnail';

/** Shared receipt presentation for operation tables. */
export function ReceiptCell({ receipts, onOpen, onUpload, onReplace, onAppend, expanded = false }: {
  receipts: string[];
  onOpen: (index: number) => void;
  onUpload?: () => void;
  onReplace?: () => void;
  onAppend?: () => void;
  expanded?: boolean;
}) {
  if (!receipts.length) return onUpload ? <button type="button" onClick={onUpload} title="Subir comprobante"
    className="h-10 text-[11px] font-medium text-muted-foreground hover:text-primary transition-colors inline-flex items-center gap-1 px-2 py-1 rounded hover:bg-muted">
    <i className="ri-upload-cloud-line text-xs" aria-hidden="true" /><span>Subir</span>
  </button> : expanded ? <span className="text-xs text-muted-foreground">Sin comprobante</span> : null;

  return <div className={'flex items-center gap-1.5 ' + (expanded ? 'min-h-24 flex-wrap' : 'h-10 justify-center')}>
    <div className={'flex items-center gap-1 ' + (expanded ? 'flex-wrap' : 'max-w-[120px] overflow-x-auto')}>
      {receipts.map((receipt, index) => <button key={receipt + ':' + index} type="button" onClick={() => onOpen(index)}
        title="Ver comprobante en formato 9:16" aria-label={'Ver comprobante ' + (index + 1)}
        className={'group relative shrink-0 overflow-hidden rounded-md border border-border/80 shadow-xs hover:ring-2 hover:ring-primary transition-all bg-muted ' + (expanded ? 'h-24 w-14' : 'h-10 w-6')}
        style={{ aspectRatio: '9/16' }}>
        <ReceiptThumbnail receipt={receipt} />
        <span className="absolute inset-0 bg-black/35 opacity-0 group-hover:opacity-100 flex items-center justify-center text-white text-[10px] transition-opacity"><i className="ri-zoom-in-line" aria-hidden="true" /></span>
      </button>)}
    </div>
    {onReplace && <button type="button" onClick={onReplace} title="Reemplazar comprobante"
      className="p-1 rounded text-muted-foreground hover:text-foreground hover:bg-muted transition-colors"><i className="ri-pencil-line text-xs" aria-hidden="true" /></button>}
    {onAppend && <button type="button" onClick={onAppend} title="Añadir otro comprobante"
      className="p-1 rounded text-muted-foreground hover:text-primary hover:bg-primary/10 transition-colors"><i className="ri-add-line text-xs font-bold" aria-hidden="true" /></button>}
  </div>;
}
