-- Styles only the hub's own pages use. They are inlined on those pages and never
-- written to a category, so they may change without another setup run.
--
-- A page file adds its rules with FH.css.add(text). Everything tappable is at
-- least 2.75rem (44px) high: the pages are used with a thumb.
--
--   fh-strip       the row of page links at the top
--   fh-capture     the capture box; fh-kinds its kind switch, fh-fields its fields
--   fh-btn--main   the one main button of a form
--   fh-input       every text field, date field and select
--   fh-tick        round tick box in front of a to-do
--   fh-pop         a small panel behind a button; fh-pop__body the panel
--   fh-fold        a section that starts closed; fh-count its number of entries
--   fh-who         one person's block in Today; fh-who__name its heading
--   fh-toast       the status line with Undo
--   fh-ai          what an AI has filled in: a violet edge, and the words in fh-ai__says

local PAGE = { [[
.fh-hub .fh-btn,.fh-hub .fh-input,.fh-strip a,.fh-pop summary{min-height:2.75rem;box-sizing:border-box}
.fh-hub .fh-btn{display:inline-flex;align-items:center;justify-content:center;cursor:pointer;font-family:inherit;line-height:1.2;text-align:center}
.fh-hub .fh-btn--main{background:var(--fh-link);border-color:var(--fh-link);color:#fff;font-weight:600}
.fh-hub .fh-btn--main:hover{background:var(--fh-info-ink)}
.fh-hub .fh-btn[hidden]{display:none}
.fh-about>*+.fh-field,.fh-about .fh-pair{margin-top:.5rem}
.fh-also[hidden],.fh-hub .fh-also .fh-btn[hidden]{display:none}.fh-pair>.fh-also,.fh-pair>.fh-check{grid-column:1/-1}.fh-pair>.fh-check{flex-wrap:nowrap}.fh-also input{margin:0 .3rem 0 0;border-color:#57534e}.fh-also p{margin:.5rem 0 .25rem;font-size:.8125rem}.fh-hub .fh-also .fh-btn{padding:.25rem .5rem;min-width:2.75rem}
.fh-hub .fh-btn[disabled]{opacity:.6;cursor:default}
.fh-hub .fh-input{width:100%;border:1px solid #78716c;border-radius:.375rem;padding:.4rem .6rem;font:inherit;font-size:1rem;background:var(--fh-surface);color:var(--fh-ink)}
.fh-hub select.fh-input{appearance:none;padding-right:2rem;text-overflow:ellipsis;background-image:linear-gradient(45deg,transparent 50%,currentColor 50%),linear-gradient(-45deg,transparent 50%,currentColor 50%);background-position:right .95rem center,right .65rem center;background-size:.35rem .35rem;background-repeat:no-repeat}
@media(max-width:40rem){.fh-hub .fh-item--wide{display:grid;grid-template-columns:auto minmax(0,1fr) auto;gap:0}.fh-item--wide .fh-tick{grid-row:1;margin-right:.35rem}.fh-item--wide .fh-item__main{grid-column:2}.fh-hub .fh-item--wide .fh-item__meta.fh-item__meta{grid-column:2;grid-row:2;max-width:none;justify-content:flex-start;padding-bottom:.5rem}.fh-item--wide .fh-item__actions{grid-column:3;grid-row:1}#today-h{position:absolute;width:1px;height:1px;overflow:hidden;clip-path:inset(50%)}}
.fh-hub :is(a,button,input,select,textarea,summary):focus-visible{outline:2px solid var(--fh-link);outline-offset:2px}
.fh-field label,.fh-kinds legend{display:block;font-size:.8125rem;color:var(--fh-muted);margin:0 0 .15rem;padding:0}
.fh-strip ul{position:relative;display:flex;gap:.25rem;list-style:none;margin:0 0 .75rem;padding:.15rem;overflow-x:auto}
.fh-strip a{display:flex;align-items:center;padding:.25rem .85rem;border-radius:.5rem;text-decoration:none;white-space:nowrap;font-weight:500}
.fh-strip a:hover{background:var(--fh-soft)}
.fh-strip a[aria-current]{background:var(--fh-info-bg);color:var(--fh-info-ink);font-weight:700}
.fh-people-filter ul{position:relative;display:flex;flex-wrap:nowrap;overflow-x:auto;gap:.4rem;list-style:none;margin:0 0 .75rem;padding:.15rem}
.fh-people-filter a{white-space:nowrap}
.fh-capture{background:var(--fh-surface);border:1px solid var(--fh-line);border-left:4px solid var(--fh-link);border-radius:.5rem;padding:.75rem 1rem;margin:0 0 1rem}
.fh-capture__label{display:block;font-weight:700;margin:0 0 .35rem}
.fh-capture__line{display:flex;gap:.5rem}
.fh-capture__line .fh-input{flex:1 1 auto;min-width:0}
.fh-capture__line .fh-input::placeholder{color:transparent}
.fh-hub [data-fh-form=shop_add] .fh-input::placeholder{color:var(--fh-muted)}
.fh-capture__hint{font-size:.8125rem;margin:.35rem 0 0}
@media (max-width:40rem){.fh-strip ul{gap:.1rem}.fh-strip a{padding:.25rem .65rem}.fh-capture__hint .fh-wide{display:none}.fh-capture{padding:.6rem .75rem;margin-bottom:.75rem}}
.fh-capture:has(#fh-capture-more:not([hidden])) #fh-capture-hint{display:none}
.fh-tick--ahead{visibility:hidden}
.fh-hub .fh-tick--later:hover span,.fh-hub .fh-tick--later:active span,.fh-hub .fh-tick--later.fh-busy span{background:none;border-color:#57534e}.fh-hub .fh-tick--later span{border-style:dashed;border-width:1.5px;opacity:.6}
.fh-item--off s{color:var(--fh-muted)}
.fh-hub .fh-paused{list-style:none}.fh-hub .fh-paused summary{padding:.8rem 0;min-height:2.75rem;box-sizing:border-box;color:var(--fh-muted);font-size:.875rem;cursor:pointer;overflow-wrap:anywhere;text-decoration:underline;text-underline-offset:.2em}.fh-hub .fh-paused summary::before{content:"▸ ";content:"▸ " / ""}.fh-hub .fh-paused [open]>summary::before{content:"▾ ";content:"▾ " / ""}.fh-hub .fh-pop__paused{flex:1 0 100%;margin:0}.fh-hub .fh-pause__for{margin:0 0 .5rem}.fh-hub .fh-paused ul{list-style:none;margin:0;padding:0}
.fh-first{align-items:start}
.fh-removed{list-style:none;margin:.5rem 0 0;padding:0}
.fh-week .fh-item--ticked .fh-item__main a{color:var(--fh-muted)}
.fh-pop__body .fh-save{position:sticky;bottom:0;z-index:1;margin:0;padding:.5rem 0;background:var(--fh-surface);border-top:1px solid var(--fh-line)}.fh-pop__body form:has(.fh-save) :is(input,select,summary){scroll-margin-bottom:5rem}
.fh-pop__page{margin:.5rem 0 0;font-size:.875rem}
.fh-over{margin-left:.35rem;color:var(--fh-muted);font-size:.8125rem}.fh-item--over a:not(.fh-btn),.fh-item--over .fh-clock{color:var(--fh-muted);font-weight:400}.fh-item--over .fh-due--soon,.fh-item--over .fh-clash:has(.fh-due--soon){display:none}
.fh-whose{color:var(--fh-muted);text-decoration:underline dotted;text-underline-offset:.2em;cursor:pointer;display:inline-flex;align-items:center;min-height:2.75rem}
.fh-capture__says{margin:.6rem 0 0;font-weight:700;overflow-wrap:anywhere}
.fh-capture__read{display:flex;flex-wrap:wrap;gap:.35rem .75rem;align-items:center;margin:.6rem 0 0}.fh-capture__read .fh-capture__says{margin:0}.fh-capture .fh-draft{margin:.6rem 0 0}.fh-capture.fh-busy #fh-capture-rows,.fh-capture.fh-busy .fh-capture__ask{display:none}
.fh-capture__ask:not([hidden]){display:flex;flex-wrap:wrap;gap:.35rem .5rem;align-items:center;margin:.5rem 0 0}.fh-capture__ask p{margin:0}
.fh-reads:not([hidden]){display:grid;gap:.35rem}.fh-pop__body form:has(.fh-reads:not([hidden]))>[id$="-hint"]{display:none}
.fh-gifts a{display:inline-flex;align-items:center;min-height:2.75rem}
.fh-pair{display:grid;grid-template-columns:1fr 1fr;gap:.6rem}.fh-pair .fh-field{min-width:0}
.fh-pair .fh-input{width:100%;min-width:0}
.fh-pair>.fh-field:has([id$="-with"] option[value^="in turns"]){grid-column:1/-1}
.fh-pop__body .fh-kinds{margin:0}.fh-pop__foot{border-top:1px solid var(--fh-line);padding-top:.6rem}
.fh-hub .fh-pop__body .fh-pop__foot{margin:.6rem 0 0}
.fh-about,.fh-more{border-top:1px solid var(--fh-line);padding-top:.25rem}
.fh-pop__body:has(>.fh-change[open]) .fh-as-is{display:none}.fh-every>:first-child{grid-column:1/-1}.fh-every:has([name=repeats] option[value=""]:checked)+.fh-every{display:none}@media (max-width:40rem){.fh-pop__body:has(>.fh-change[open])>:is(.fh-actions,.fh-about,.fh-more,form){display:none}}.fh-pause[open]{flex:1 0 100%}.fh-hub .fh-pause form{display:flex;flex-wrap:wrap;align-items:end;gap:.5rem;margin:.5rem 0}.fh-hub .fh-change{margin:0}.fh-change[open]>summary{display:none}
.fh-hub :is(.fh-about,.fh-more)>summary{display:flex;align-items:center;color:var(--fh-link);cursor:pointer}
.fh-hub .fh-item__meta .fh-pop summary.fh-due{min-height:2.75rem;display:inline-flex;align-items:center;cursor:pointer;text-align:left}
.fh-hub .fh-pop__body p{margin:0}
@media (min-width:40rem){.fh-days .fh-item__main:has(.fh-clock){display:flex;flex-wrap:wrap;gap:0 .4rem;align-items:baseline}}
.fh-clash{display:block;flex:1 0 100%;padding-bottom:.4rem}.fh-days .fh-clock{white-space:nowrap}
.fh-item--done .fh-tick span::after,.fh-item--ticked .fh-tick span::after,.fh-tick.fh-busy span::after{content:"\2713";color:var(--fh-surface);font-weight:700;font-size:.9rem;line-height:1.35;display:block;text-align:center}
.fh-days .fh-item__main a{min-width:0}
.fh-ask{align-items:center;margin:0 0 .75rem}.fh-hub .fh-ask p{margin:0;font-weight:600}
.fh-hub .fh-link{border:0;background:none;padding:.65rem .25rem;font:inherit;color:var(--fh-link);text-decoration:underline;cursor:pointer}
.fh-item--done{opacity:.65}.fh-item--done .fh-item__main{text-decoration:line-through}
.fh-item--done .fh-tick span,.fh-item--ticked .fh-tick span,.fh-hub .fh-tick.fh-busy span{background:var(--fh-ok-ink);border-color:var(--fh-ok-ink)}
.fh-kinds{border:0;margin:.6rem 0 .5rem;padding:0;display:flex;flex-wrap:wrap;gap:.4rem}
.fh-kinds[hidden],#fh-capture-kinds-more{display:none}
.fh-kinds legend{float:left;width:100%}
#fh-capture-change span{white-space:pre}
@media (max-width:40rem){.fh-capture__as{display:flex;flex-wrap:wrap;gap:.4rem;margin:.5rem 0 0}.fh-capture__as .fh-kinds{margin:0}#fh-capture-kinds-more{display:inline-flex}
#fh-capture-change span,#fh-capture-kinds:not(.fh-kinds--all) :is(legend,.fh-kind--far){position:absolute;width:1px;height:1px;overflow:hidden;clip-path:inset(50%);white-space:nowrap}}
.fh-kind{position:relative;display:inline-flex}.fh-kind[hidden]{display:none}
.fh-kind input{position:absolute;opacity:0;inset:0;width:100%;height:100%;margin:0;cursor:pointer}
.fh-kind span{display:inline-flex;align-items:center;min-height:2.75rem;box-sizing:border-box;border:1px solid var(--fh-line);border-radius:9999px;padding:.25rem .85rem;font-size:.875rem;background:var(--fh-surface)}
.fh-kind input:checked+span{background:var(--fh-info-bg);color:var(--fh-info-ink);border-color:var(--fh-info-ink);font-weight:700}
.fh-kind--maybe input:not(:checked)+span{border:2px dashed var(--fh-link);font-weight:700}.fh-kind--maybe input:not(:checked)+span::after{content:"?";margin-left:.1rem}
.fh-rows{list-style:none;margin:.5rem 0 0;padding:0}.fh-rows[hidden]{display:none}.fh-rows li{display:flex;align-items:center;gap:.6rem;border-top:1px solid var(--fh-line);padding:.15rem 0}
.fh-rows strong{flex:0 0 4.75rem;font-size:.8125rem;color:var(--fh-muted)}.fh-rows span{flex:1 1 auto;min-width:0;overflow-wrap:anywhere}.fh-hub .fh-rows .fh-btn{flex:none;min-width:2.75rem;font-size:1.25rem}.fh-hub .fh-rows .fh-btn:only-child{font-size:1rem}
.fh-kind input:focus-visible+span{outline:2px solid var(--fh-link);outline-offset:2px}
.fh-fields{display:grid;grid-template-columns:repeat(auto-fit,minmax(8.5rem,1fr));gap:.5rem .75rem}
.fh-fields[hidden],.fh-fields>[hidden]{display:none}.fh-capture__as+.fh-fields{margin-top:.6rem}.fh-fields__wide{grid-column:1/-1}.fh-fields__wide .fh-kinds{margin:0}
.fh-item__meta{font-size:.875rem}
.fh-item{align-items:center}
.fh-month__day a{line-height:1.5rem}
.fh-hub .fh-item__main a{display:inline-block;box-sizing:border-box;min-height:2.75rem;padding:.65rem 0}
.fh-item__actions{display:flex;flex-wrap:wrap;gap:.35rem;align-items:center;margin-left:auto}
.fh-item--late .fh-item__main{font-weight:600}
.fh-hub .fh-item--stack{display:grid;grid-template-columns:auto minmax(0,1fr) auto;gap:0}.fh-item--stack .fh-tick{grid-row:1/3;margin-right:.35rem}.fh-item--stack .fh-item__main{grid-column:2}.fh-hub .fh-item--stack .fh-item__meta.fh-item__meta{grid-column:2;grid-row:2;max-width:none;justify-content:flex-start;padding-bottom:.5rem}.fh-item--stack .fh-item__actions{grid-column:3;grid-row:1/3}
.fh-tick{flex:none;width:2.75rem;height:2.75rem;margin:0 -.25rem 0 -.5rem;border:0;background:none;padding:0;cursor:pointer;display:inline-flex;align-items:center;justify-content:center}
.fh-tick span{width:1.5rem;height:1.5rem;border:2px solid #57534e;border-radius:9999px;background:var(--fh-surface);box-sizing:border-box}
.fh-tick:hover span{background:var(--fh-ok-bg);border-color:var(--fh-ok-ink)}
.fh-tick[aria-pressed=true] span{background:var(--fh-ok-ink);border-color:var(--fh-ok-ink)}
.fh-pop{position:relative}
.fh-pop summary{list-style:none}
.fh-pop summary::-webkit-details-marker{display:none}
.fh-pop summary::after{content:"";margin-left:.4rem;border:.3rem solid transparent;border-top-color:currentColor;border-bottom:0}
.fh-pop__body{position:absolute;right:0;z-index:20;width:min(19rem,calc(100vw - 3rem));background:var(--fh-surface);border:1px solid var(--fh-line);border-radius:.5rem;box-shadow:0 .5rem 1.5rem rgba(0,0,0,.18);padding:.75rem;margin-top:.25rem;display:grid;grid-template-columns:minmax(0,1fr);gap:.6rem}
.fh-pop__body .fh-actions{margin:0}
.fh-pop__body form{display:grid;grid-template-columns:minmax(0,1fr);gap:.6rem;margin:0}
.fh-fold>summary{display:flex;align-items:center;gap:.5rem;cursor:pointer;min-height:2.75rem;list-style:none}
.fh-fold>summary::-webkit-details-marker{display:none}
.fh-fold>summary::before{content:"";border:.35rem solid transparent;border-left-color:currentColor;border-right:0;transition:transform .15s}
.fh-fold[open]>summary::before{transform:rotate(90deg)}
.fh-fold .fh-section__title{margin:0}
.fh-count{border-radius:9999px;background:var(--fh-neutral-bg);color:var(--fh-neutral-ink);font-size:.8125rem;font-weight:600;padding:.05rem .55rem}
.fh-days{display:grid;gap:0 1.5rem}
.fh-who{padding:.5rem 0;border-top:1px solid var(--fh-line)}
.fh-who:first-of-type{border-top:0}
.fh-who__name{font-size:.9375rem;font-weight:700;margin:0}
.fh-who .fh-item{border-top:0;padding:0}
.fh-clock{font-variant-numeric:tabular-nums;font-weight:600;color:var(--fh-ink)}
.fh-toast{position:fixed;left:50%;bottom:1rem;transform:translateX(-50%);z-index:60;display:flex;align-items:center;gap:.5rem;width:max-content;max-width:calc(100vw - 2rem);box-sizing:border-box;background:#1c1917;color:#fff;border-radius:.5rem;padding:.4rem .5rem .4rem 1rem;box-shadow:0 .5rem 1.5rem rgba(0,0,0,.3)}
.fh-toast[hidden]{display:none}
.fh-toast p{margin:0;min-width:0}.fh-hub .fh-toast :is(#fh-undo,#fh-toast-close){flex:none;overflow-wrap:normal;white-space:nowrap}
.fh-toast:has(#fh-choices:not([hidden])){flex-wrap:wrap}.fh-choices{display:flex;flex-wrap:wrap;gap:.5rem}.fh-choices[hidden]{display:none}
.fh-toast a{color:#bfdbfe}
.fh-hub .fh-toast .fh-btn{background:transparent;color:#fff;border-color:#a8a29e}
.fh-toast--bad{background:#7f1d1d}
.fh-ago-line{margin:0 0 0 -.25rem;font-size:.875rem}@media (min-width:64rem){.fh-ago-line{display:none}}
.fh-toast--tucked{padding-left:.5rem}.fh-hub #fh-toast.fh-toast--tucked #fh-undo{flex:0 1 auto;min-width:0;overflow:hidden;text-overflow:ellipsis}.fh-hub #fh-toast.fh-toast--tucked #fh-toast-close{position:static}.fh-hub .fh-toast--tucked :is(p,#fh-choices,#fh-offer){display:none}.fh-hub .fh-toast--tucked.fh-toast--asks #fh-choices:not([hidden]){display:flex;flex-wrap:nowrap;overflow-x:auto;order:3;flex:1 0 100%;padding:3px}
.fh-busy{opacity:.65}
.fh-dots{list-style:none;min-width:2.75rem;display:inline-flex;align-items:center;justify-content:center;border-radius:.375rem;cursor:pointer;font-size:1.5rem;line-height:1;color:var(--fh-muted)}
.fh-dots:hover{background:var(--fh-soft);color:var(--fh-ink)}
.fh-pop--quiet summary::after{display:none}
.fh-pop__body h3{margin:0}
.fh-pop__body[data-fh-of]::before{content:attr(data-fh-of);font-weight:600;overflow-wrap:anywhere}
@media (min-width:40rem){.fh-pop__body:has(>.fh-change){width:min(30rem,calc(100vw - 3rem))}.fh-pop__body>.fh-change .fh-pair{grid-template-columns:repeat(3,minmax(0,1fr))}}
@media (min-width:64rem){.fh-days,.fh-cols{display:grid;grid-template-columns:minmax(0,1fr) minmax(0,1fr)}.fh-cols{gap:0 1rem;align-items:start}}
@media (max-width:40rem){.fh-item__actions:not(:has(>.fh-pop--quiet)){margin-left:0}.fh-item__actions>.fh-pop:first-child:not(.fh-pop--quiet) .fh-pop__body{right:auto;left:0}.fh-item:has(.fh-pop--quiet){flex-wrap:nowrap}.fh-item:has(.fh-pop--quiet) .fh-item__main{flex:1 1 auto}.fh-item:has(.fh-pop--quiet) .fh-item__meta{flex:0 1 auto;justify-content:flex-end;max-width:45%}}
.fh-hub .fh-ai{border-left:3px solid #7c3aed;padding-left:.6rem}.fh-hub .fh-ai__says{color:#6d28d9;font-size:.75rem;font-weight:600;white-space:nowrap}
.fh-capture__ai{display:none;margin:.5rem 0 0}.fh-capture__photos:has(.fh-chosen li)+.fh-capture__ai[data-images],.fh-capture__ai[data-pasted]{display:block}
.fh-read-way{margin:-.35rem 0 .75rem;font-size:.875rem}.fh-read-way a{display:inline-flex;align-items:center;min-height:2.75rem}
.fh-read-wait{border:1px solid var(--fh-line);border-left:4px solid var(--fh-plans);border-radius:0 .5rem .5rem 0;background:var(--fh-warn-bg);color:var(--fh-warn-ink);padding:.4rem .75rem;margin:0 0 .75rem;display:flex;flex-wrap:wrap;align-items:center;gap:.25rem .75rem}
.fh-read-wait p{margin:0;font-weight:600}.fh-read-wait ul{list-style:none;margin:0;padding:0;flex:0 1 auto;min-width:0}.fh-read-wait__row{display:flex;flex-wrap:wrap;align-items:center;gap:.35rem .5rem;padding:.15rem 0}.fh-read-wait__do{display:inline-flex;flex-wrap:wrap;gap:.5rem}.fh-hub .fh-read-wait .fh-muted{color:inherit}
@media (prefers-reduced-motion:reduce){.fh-fold>summary::before{transition:none}}
@media (forced-colors:active){.fh-kind input:checked+span,.fh-strip a[aria-current]{outline:2px solid CanvasText}.fh-tick[aria-pressed=true] span{background:CanvasText}.fh-toast{border:1px solid CanvasText}}
@media print{.fh-strip,.fh-capture,.fh-toast,.fh-item__actions,.fh-tick{display:none}}
]] }

function FH.css.add(text)
    PAGE[#PAGE + 1] = text
end

function FH.css.hub()
    return table.concat(PAGE, "\n")
end
