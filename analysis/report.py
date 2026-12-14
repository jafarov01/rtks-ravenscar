"""Re-read raw evidence. All timing columns are ms except E3 (ns)."""
import argparse
import csv
import json
from pathlib import Path
from statistics import median
import sys

HERE = Path(__file__).resolve().parent
sys.path[:0]=[str(HERE),str(HERE.parent/'code')]
import campaign as c
import rta

def collisions(jobs):
    """Match actual stamps within the producer's execution window, not nominal phase alone."""
    for rp in jobs['RP']:
        def children(t):
            return [q for q in jobs[t] if rp['start']<=q['release']<=rp['end']]
        ocp,alr=children('OCP'),children('ALR')
        if ocp and alr:
            cpu=sum(q['cpu'] for q in (rp,ocp[0],alr[0]))/1e6
            response=(alr[0]['end']-alr[0]['release'])/1e6
            yield rp['seq'],cpu,response,int(response>1000)

def save(folder,name,fields,rows):
    with (folder/(name+'.csv')).open('w',newline='') as f:
        writer=csv.writer(f)
        writer.writerow(fields.split())
        writer.writerows(rows)

def process(folder):
    folder=folder.resolve()
    mode=(folder/'mode').read_text().strip()
    quick=mode=='REHEARSAL'
    br=folder.parent
    c.require((quick and (br/'mode').read_text().strip()=='rehearsal') or
              (mode=='HOST' and (br/'mode').read_text().strip()=='host' and
               'BRING-UP PASSED' in (br/'summary.md').read_text()),'mode or gate')
    runs=json.loads((folder/'runs.json').read_text())
    c.require([tuple(row[:5]) for row in runs]==list(c.matrix(quick)), 'run matrix incomplete')
    cpu=int((br/'cpu').read_text())
    identity=json.loads((br/'identity.json').read_text())
    c.require(identity[0]==cpu and len(identity)==10,'session identity')
    if not quick:
        import check_gate
        for lang in ['ada','cpp']:
            path=br/f'{lang}-gate.csv'
            c.verify_binary(path,lang,identity)
            c.inspect_run(path,lang,cpu,60,5,c.planned_loads(br,lang,'T3',1.,False))
            c.require(check_gate.main([str(path),'--standalone',str(br/f'standalone-{lang}.txt')])==0,'calibration gate')
    out=folder/'derived'
    out.mkdir(exist_ok=True)
    (out/'results.tex').unlink(missing_ok=True)
    details=[]; events=[]; summary=[]; bench=[]; reference=[]
    for lang in ['ada','cpp']:
        for rep in [1,2]:
            values=c.check_e3(folder/f'e3-{lang}-{rep}.csv',quick)
            for name,stats in values.items():
                bench.append([lang,rep,name,*stats])
    for lang,rule,shape,scale,rep,loads,name in runs:
        c.require(name==f'{lang}-{rule}-{shape}-{scale:.2f}-{rep}.csv','file identity')
        path=folder/'traces'/name
        c.verify_binary(path,lang,identity)
        c.require(loads==c.planned_loads(br,lang,shape,scale,quick),'load plan mismatch')
        guard=[]
        jobs,rels=c.inspect_run(path,lang,cpu,16 if quick else 151,rule,loads,guard)
        stats=c.trace.analyse(jobs,guard=guard)
        paired=list(collisions(jobs))
        c.require([v[0] for v in paired]==(list(range(12,len(jobs['RP'])+1,15)) if rule==5 else []),'collision mismatch')
        events.extend([name,*v] for v in paired)
        med={k:median(s['cpu']) for k,s in stats.items()}
        util=(med['RP']+med['OCP']/rule+med['ALR']/3)/10
        censored=sum(len(rels[t])-len(jobs[t]) for t in ['OCP','ALR','EES'])
        misses=sorted((q['release']+int(s['deadline_ms']*1e6),t,q['seq'])
                      for t,s in stats.items() for q in jobs[t]
                      if q['end']-q['release']>s['deadline_ms']*1e6)
        dev=max(abs(med[t]/(v*scale)-1) for t,v in c.fit.SHAPES[shape].items())
        if not quick and scale==1. and shape!='T3':
            c.require(dev<=.03,'high load calibration failed')
        status='OUTSIDE' if dev>.03 else ('CENSORED' if censored else 'MATCHED')
        summary.append([name,lang,rule,shape,scale,rep,round(util,4),len(misses),
                        '%s#%d'%misses[0][1:] if misses else '-',censored,round(100*dev,3),status])
        # Counterfactual independent-task model, using observed CPU maxima.
        # Zero blocking/overhead is deliberate. Do not copy board costs into Linux.
        names=dict(zip(['EES','RP','OCP','ALR'],[a[0] for a in rta.TASKS]))
        maxima={names[t]:max(s['cpu']) for t,s in stats.items()}
        pred={x[0]:x[3] for x in rta.rta(maxima,blocking=dict.fromkeys(maxima,0.))}
        for t,s in stats.items():
            details.append([name,t,s['jobs'],s['misses'],sum(s['pre']),med[t],max(s['cpu']),
                            median(s['jit']),max(s['jit']),median(s['resp']),c.trace.quantile(s['resp'],.99),
                            max(s['resp']),round(pred[names[t]],6)])
        if shape=='T15' and rule==3 and scale==1 and not quick:
            # 19 release slots measured from the first scheduled RP release.
            start=jobs['RP'][0]['release']
            for t,s in stats.items():
                ids=[i for i,q in enumerate(jobs[t]) if q['release']<start+19_000_000_000]
                reference.append([name,t,len(ids),sum(s['pre'][i] for i in ids),
                                  sum(s['resp'][i]>s['deadline_ms'] for i in ids)])
    save(out,'summary','trace language rule shape scale repeat util_pct misses first_deadline pending max_error_pct load_status',summary)
    save(out,'tasks','trace task jobs misses higher_starts cpu_med cpu_max latency_med latency_max response_med response_p99 response_max independent_iteration',details)
    save(out,'collisions','trace parent_RP combined_cpu ALR_response missed',events)
    save(out,'e3','language repeat metric n min median p99 p999 max',bench)
    save(out,'table16','trace task jobs higher_starts misses',reference)
    md=[f'# {mode} — {len(summary)} runs','', '|Trace|Application load (%)|Misses|First|Pending|Match|','|---|---:|---:|---|---:|---|']
    md.extend('| '+' | '.join(str(row[i]) for i in (0,6,7,8,9,11))+' |' for row in summary)
    (out/'summary.md').write_text('\n'.join(md)+'\n')
    latex(out,quick,summary,details,bench)
    print(mode, len(summary),'runs,',len(events),'collisions:',out)

def latex(out,quick,rows,details,bench):
    # The manuscript only imports a host fragment. A rehearsal gets its own document.
    lines=[]
    add=lines.append
    if quick:
        add(r'\documentclass{article}\usepackage{booktabs,pgfplots}\pgfplotsset{compat=1.18}\begin{document}\section*{Rehearsal only. Invalid timing data.}')
    add(r'\begin{table}[ht]\caption{Nominal response maxima in ms over both runs. Last column counts all misses.}\centering\footnotesize\begin{tabular}{lrrrrrr}\toprule Port & Rule & RP & OCP & ALR & EES & Misses\\\midrule')
    for lang in ['ada','cpp']:
        for rule in [5,3]:
            names={r[0] for r in rows if r[1:4]==[lang,rule,'T3']}
            subset=[d for d in details if d[0] in names]
            mx=[max(d[11] for d in subset if d[1]==t) for t in c.trace.ORDER]
            add(' & '.join([lang,str(rule),*[f'{x:.3f}' for x in mx],str(sum(d[3] for d in subset))])+r'\\')
    add(r'\bottomrule\end{tabular}\end{table}')
    add(r'\begin{table}[ht]\caption{E3 medians in ns, each run separately. A dash means no samples.}\centering\footnotesize\begin{tabular}{lrrrr}\toprule Metric & Ada 1 & Ada 2 & C++ 1 & C++ 2\\\midrule')
    for m in ['action','probe','J_A','TS_no_block','handoff_half_round_trip','gap_duration']:
        add(' & '.join([m.replace('handoff_half_round_trip','Half trip').replace('_',' '),*[str(b[5] or '-') for b in bench if b[2]==m]])+r'\\')
    add(r'\bottomrule\end{tabular}\end{table}')
    add(r'\begin{figure}[ht]\centering\begin{tikzpicture}\begin{axis}[width=\linewidth,height=5cm,xlabel={Measured application load (\%)},ylabel={Missed deadlines},legend style={font=\tiny},legend pos=north west]')
    for lang,col in [('ada','blue'),('cpp','orange')]:
        for rule,mark in [(5,'*'),(3,'triangle*')]:
            pts=' '.join(f'({r[6]},{r[7]})' for r in rows if r[1:3]==[lang,rule] and r[3]!='T3')
            add(r'\addplot[only marks,mark='+mark+','+col+'] coordinates {'+pts+r'};\addlegendentry{'+lang+' '+str(rule)+'}')
    add(r'\end{axis}\end{tikzpicture}\caption{All ramp observations, including repeats. Utilization uses the actual release rule.}\end{figure}')
    if quick:
        add(r'\end{document}')
    (out/('rehearsal.tex' if quick else 'results.tex')).write_text('\n'.join(lines)+'\n')

if __name__=='__main__':
    process(Path(sys.argv[1]))
