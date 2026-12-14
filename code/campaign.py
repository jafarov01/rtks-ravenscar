"""One machine/session. Rehearsals use shortened runs and cannot pass as results."""
import csv
import hashlib
import json
import os
from pathlib import Path
import platform
import subprocess as sp
import sys

ROOT = Path(__file__).resolve().parent
sys.path.insert(0,str(ROOT/'ada-baseline/tools'))
import calibrate_fit as fit
import analyze_trace as trace

def require(test, reason):
    if not test:
        raise ValueError(reason)

def inspect_run(path, lang, cpu, seconds, rule, loads, guard=None):
    data = path.read_text()
    meta = Path(str(path)+'.meta').read_text()
    irq = Path(str(path)+'.irq').read_text()
    lines = data.splitlines()
    h,j,r,s = trace.parse(lines)
    require(h[:5]==['H','1',lang,'CLOCK_MONOTONIC','1'] and int(h[5])>0, 'clock/header')
    require(data.count('\nH,')==data.count('\nW,')==data.count('\nP,')==1, 'header counts')
    require('# mlockall result: 0 ' in data and s.get('W')==(*loads,0) and s.get('P')==rule, 'memory, workload or rule')
    if lang=='cpp':
        require(not Path(str(path)+'.err').read_text() and any(l.startswith('# heap allocations') and l.endswith(': 0') for l in lines), 'application errors or allocations')
    else:
        require("Locking_Policy := 'C'" in meta and "Task_Dispatching_Policy := 'F'" in meta, 'binder policies')
    threads = [l.split()[-3:] for l in meta.split('# threads')[-1].splitlines()[1:] if l.startswith('#')]
    affinity=[l.split()[-1] for l in meta.splitlines() if l.startswith('# affinity ')]
    require(affinity==[str(cpu)]*len(threads), 'thread affinity mask')
    require(threads and all(t[0]=='FF' and int(t[2])==cpu for t in threads)
            and {4,6,8,12,99} <= {int(t[1]) for t in threads}, 'thread policy or pinning')
    require(all(q['release']==100000000+i*1000000000 for i,q in enumerate(j['RP'])), 'periodic release drift')
    require('no SCHED_FIFO' not in irq and 'kill(' not in irq,'IRQ source')
    require(len(j['RP'])==seconds, 'incomplete RP window')
    require(len(r['EES'])==irq.count('\nIRQ,')==(seconds+4)//5, 'interrupt count')
    for t in trace.ORDER:
        jobs=j[t]
        require(jobs and s.get(t)==(len(jobs),0,len(r[t]),0), f'{t} missing or dropped records')
        require([q['seq'] for q in jobs]==list(range(1,len(jobs)+1)), f'{t} sequence')
        require(all(q['start']<=q['end'] and q['cpu']>=0 for q in jobs), f'{t} timestamps')
        require(any(q['cpu']>0 for q in jobs),f'{t} CPU clock')
    for t,first,step in [('OCP',2,rule),('ALR',3,3)]:
        parents=j['RP'][first-1::step]
        require(len(r[t])==len(parents) and all(q['start']<=x<=q['end'] for q,x in zip(parents,r[t])), f'{t} release schedule')
    require(not trace.pair_releases(j,r),'merged releases need manual analysis')
    if seconds==151:
        # Keep the 151st producer live so an unfinished ALR job can still
        # be preempted. Exclude the guard slot from the scored releases.
        require(len(j['EES'])==31,'guard IRQ missing')
        for task in ('RP','EES'):
            extra=j[task].pop()
            if guard is not None:
                guard.append((task,extra))
        r['EES'].pop()
        require(all(len(r[t])==len(j[t]) for t in ('OCP','ALR','EES')),'unfinished jobs after guard')
    return j,r

def fingerprint(cpu):
    files=[ROOT/'cpp-port/build'/f for f in ['e3','calibrate','rtks_app']]
    files.extend(ROOT/'ada-baseline'/('obj-linux-'+platform.machine())/'obj'/f for f in ['e3','calibrate','gee'])
    return [int(cpu),platform.node(),platform.release(),Path('/proc/sys/kernel/random/boot_id').read_text().strip(),
            *[hashlib.sha256(p.read_bytes()).hexdigest() for p in files]]

def verify_binary(path,lang,identity):
    rows=[line for line in Path(str(path)+'.meta').read_text().splitlines() if line.startswith('# binary:')]
    require(len(rows)==1 and rows[0].split()[-1]==identity[9 if lang=='ada' else 6], 'different application binary')

def planned_loads(folder,lang,shape,scale,quick):
    points=fit.read(folder/f'calibrate-{lang}.c.txt')
    require([p['k'] for p in points]==[100,1000,3000,10000,30000],'calibration points')
    slope,offset,error=fit.fit(points)
    require(slope>0 and (quick or error<=.03),'unreliable calibration')
    return [max(1,round((t*scale*1e6-offset)/slope)) for t in fit.SHAPES[shape].values()]

def gate(folder,cpu):
    identity=fingerprint(cpu)
    for lang in ['ada','cpp']:
        path=folder/(lang+'-gate.csv')
        loads=tuple(map(int,(folder/f'fit-{lang}.txt').read_text().split('gee SECONDS ')[1].splitlines()[0].split()))
        verify_binary(path,lang,identity)
        inspect_run(path,lang,cpu,21 if (folder/'mode').read_text().strip()=='rehearsal' else 60,5,loads)
    (folder/'identity.json').write_text(json.dumps(identity))

def matrix(quick):
    # Alternate the language order on repetition. Recheck ambiguous boundaries.
    for rep in [1,2]:
        for lang in (['ada','cpp'] if rep==1 else ['cpp','ada']):
            for rule in [5,3]:
                yield lang,rule,'T3',1.,rep
            if quick:
                if rep==1:
                    for rule in [5,3]:
                        yield lang,rule,'T15',1.,rep
                continue
            for rule,shape,grid,repeat in [
                    (5,'T6',[.90,.95,1.,1.01,1.03,1.06],[1.,1.01,1.03]),
                    (5,'T15',[.60,.65,.67,.70,.80,1.],[.65,.67]),
                    (3,'T15',[.80,1.],[1.])]:
                for scale in (grid if rep==1 else repeat):
                    yield lang,rule,shape,scale,rep

def arguments(quick):
    return [('ja',100 if quick else 10000,10),('ts',100000),('handoff',20000),
            ('action',),('probe',),('gaps',1 if quick else 10,1000)]

def check_e3(path,quick):
    rows = list(csv.reader(path.read_text().splitlines()))
    expected={'action':3000,'probe':3000,'J_A':100 if quick else 10000,'TS_no_block':100000,
              'clock_read_pair':100000,'handoff_half_round_trip':20000,'gap_duration':None,'gap_interval':None}
    values={}
    for tag,name,n,*xs in rows:
        if name=='gap_count_per_s':
            continue
        require(tag=='E3' and name in expected and name not in values and len(xs)==5,'E3 schema')
        n=int(n)
        require(n>=0 and expected[name] in (None,n),f'bad E3 sample count {name}')
        if n:
            numbers=list(map(int,xs))
            require(numbers==sorted(numbers) and numbers[0]>=0,'E3 quantile order')
        values[name]=[n,*xs]
    require(values.keys()==expected.keys() and values['gap_interval'][0]==max(0,values['gap_duration'][0]-1),'incomplete E3')
    return values

def authorization(folder,cpu):
    mode=(folder/'mode').read_text().strip()
    require(mode in ['rehearsal','host'] and int((folder/'cpu').read_text())==cpu,'incorrect host settings')
    if mode=='host':
        require(os.getenv('FORCE','0')=='0' and os.getenv('QUICK','0')=='0','no production bypass')
        require('BRING-UP PASSED' in (folder/'summary.md').read_text(),'calibration failed')
    require(json.loads((folder/'identity.json').read_text())==fingerprint(cpu),'changed machine, boot or binaries')
    return mode=='rehearsal'

def execute(folder,cpu):
    quick=authorization(folder,cpu)
    out=folder/('development' if quick else 'experiments')
    out.mkdir(exist_ok=False)
    (out/'traces').mkdir()
    (out/'mode').write_text('REHEARSAL' if quick else 'HOST')
    duration=16 if quick else 151
    rt=['systemd-run','--quiet','--scope','-p',f'AllowedCPUs={cpu}','taskset','-c',str(cpu),'chrt','-f','50']
    for rep in [1,2]:
        for lang in (['ada','cpp'] if rep==1 else ['cpp','ada']):
            binaries=ROOT/('ada-baseline/obj-linux-'+platform.machine()+'/obj' if lang=='ada' else 'cpp-port/build')
            dst=out/f'e3-{lang}-{rep}.csv'
            with dst.open('w') as stream:
                for args in arguments(quick):
                    sp.run([*rt,binaries/'e3',*map(str,args)],stdout=stream,timeout=200,check=True)
            check_e3(dst,quick)
            print(dst,flush=True)
    records=[]
    for lang,rule,shape,scale,rep in matrix(quick):
        loads=planned_loads(folder,lang,shape,scale,quick)
        name=f'{lang}-{rule}-{shape}-{scale:.2f}-{rep}.csv'
        path=out/'traces'/name
        script=ROOT/('ada-baseline' if lang=='ada' else 'cpp-port')/'tools/run-trace.sh'
        with Path(str(path)+'.log').open('w') as log:
            sp.run([script,str(duration),path,str(cpu),*map(str,loads),str(rule)],stdout=log,stderr=sp.STDOUT,check=True,timeout=duration+90)
        verify_binary(path,lang,json.loads((folder/"identity.json").read_text()))
        jobs,rels=inspect_run(path,lang,cpu,duration,rule,loads)
        if not quick and shape!='T3' and scale==1.:
            import statistics
            for t,target in fit.SHAPES[shape].items():
                actual=statistics.median(q['cpu'] for q in jobs[t])/1e6
                require(abs(actual/target-1)<=.03,f'{name} {t}: high load calibration failed ({actual} ms)')
        records.append([lang,rule,shape,scale,rep,loads,name])
        print(name,flush=True)
    (out/'runs.json').write_text(json.dumps(records,indent=2))
    print('Validated traces in',out)

if __name__=='__main__':
    {'gate':gate,'run':execute}[sys.argv[1]](Path(sys.argv[2]).resolve(),int(sys.argv[3]))
