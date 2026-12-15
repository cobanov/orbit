import "./open"
import { useEffect,useState,useRef } from 'react'
import {createRoot} from 'react-dom/client'
import {Play,Pause,RotateCcw,Box,Rotate3d,ArrowUpRight} from 'lucide-react'
import {Stage} from '../kit/stage'
import type {Act} from '../kit/act'
import {buildScene} from './scene'
import './orbit.css'

const rest={spinning:false,mode:'Material'}
type Shot=typeof rest
async function tour(a:Act<Shot>){
  a.mark('start');await a.wait(1300)
  await a.click('spin');await a.set({spinning:true})
  await a.wait(3400);a.mark('spin')
  await a.click('spin');await a.set({spinning:false})
  await a.wait(550)
  await a.click('Wireframe');await a.set({mode:'Wireframe'})
  a.mark('mesh');await a.wait(1850)
  await a.click('Material');await a.set({mode:'Material'})
  await a.wait(1300);a.mark('end')
}
function Model({shot,ready}:{shot?:Shot,ready:()=>void}){
  const ref=useRef<HTMLCanvasElement>(null)
  const [engine,init]=useState<Awaited<ReturnType<typeof buildScene>>>()
  const [failed,fail]=useState(false)
  const [mode,setMode]=useState(rest.mode),[spinning,setSpin]=useState(false)
  useEffect(()=>{
    const ctrl=new AbortController()
    buildScene(ref.current!,ctrl.signal).then(e=>{init(e);ready()}).catch(err=>{
      if(!ctrl.signal.aborted){fail(true);console.warn('Static preview',err)}
    })
    return ()=>ctrl.abort()
  },[])
  useEffect(()=>{if(shot){setMode(shot.mode);setSpin(shot.spinning)}},[shot?.mode,shot?.spinning])
  useEffect(()=>{engine?.mode(mode)},[mode,engine])
  useEffect(()=>{engine?.play(spinning)},[spinning,engine])
  return <div className="instrument" data-ready={Boolean(engine)}>
    <div className="model">
      <canvas ref={ref} tabIndex={engine?0:-1} aria-label="Turbine assembly. Drag or use the arrow keys to orbit." onKeyDown={e=>{
        if(e.key==='ArrowRight'||e.key==='ArrowLeft'){e.preventDefault();engine?.turn(e.key==='ArrowRight'?1:-1)}
      }} onDoubleClick={()=>engine?.reset()}/>
    </div>
    <svg className="axes" viewBox="-49 -49 98 98" aria-hidden="true">
      {['X','Y','Z'].map(axis=><g key={axis}><line stroke="currentColor"/><text fill="currentColor" textAnchor="middle">{axis}</text></g>)}
      <circle r="3" fill="#c0f769"/>
    </svg>
    {engine&&<>
      <div className="readout"><Box/><a href="/app/?open=turbine" aria-label="Open Turbine in viewer">Turbine.glb ↗</a><span>{engine.triangles.toLocaleString('en-US')} tris</span></div>
      <button className="reset" aria-label="Reset view" title="Reset view" onClick={()=>{setSpin(false);engine.reset()}}><RotateCcw/></button>
      <div className="modes" role="group" aria-label="Viewport controls">
        <button data-target="spin" data-cursor="hand" aria-label={spinning?'Pause':'Play'} title={spinning?'Pause':'Play rotor animation'} onClick={()=>setSpin(!spinning)}>
          <Play aria-hidden={spinning}/><Pause aria-hidden={!spinning}/>
        </button>
        <i/>
        {['Material','Clay','Wireframe'].map(name=><button key={name} aria-pressed={mode===name} data-target={name} data-cursor="hand" onClick={()=>setMode(name)}>{name}</button>)}
      </div>
      <div className="gesture"><Rotate3d/>Drag to rotate</div>
    </>}
    {failed&&<a className="still" href="/app/Turbine.glb" download>Download Turbine.glb <ArrowUpRight/></a>}
  </div>
}
function Demo(){
  const [ready,setReady]=useState(false),[manual,stop]=useState(false)
  return <div onPointerDownCapture={()=>stop(true)} onKeyDownCapture={()=>stop(true)}>
    <Stage width={700} height={590} fill compact={{width:358,height:358,below:520}} theme="dark"
      initial={rest} poster={rest} script={!manual&&ready?tour:undefined} play="once"
      cursor={!manual&&ready?{at:{wide:{x:288,y:515},compact:{x:161,y:279}},idle:650}:undefined}
      accent="#c1f85d" fidelity="realistic" className="orbit-demo">
      {s=><Model shot={manual?undefined:s} ready={()=>setReady(true)}/>}
    </Stage>
  </div>
}
createRoot(document.getElementById('demo')!).render(<Demo/>)
