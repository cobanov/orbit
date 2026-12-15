import { useEffect, useRef, useState } from 'react'
import { createRoot } from 'react-dom/client'
import { Pause, Play, RotateCcw, Box, Grid3X3 } from 'lucide-react'
import { Stage } from '../kit/stage'
import { Window } from '../kit/window'
import { Phone } from '../kit/phone'
import { Viewer } from '../../desktop/src/viewer.js'
import './orbit.css'

import type { Act } from '../kit/act'

type Shot = { playing:boolean, wire:boolean }
const rest:Shot = {playing:false, wire:false}

async function tour(a:Act<Shot>) {
  a.mark("start")
  await a.wait(860)
  await a.click('play')
  await a.set({playing:true})
  await a.wait(1700)
  a.mark("focus")
  await a.wait(2070)
  await a.click('play')
  await a.set({playing:false})
  await a.wait(620)
  await a.move('mesh')
  await a.wait(240)
  await a.click()
  await a.set({wire:true})
  a.mark("mesh")
  await a.wait(2100)
  await a.click()
  await a.set({wire:false})
  await a.wait(1200)
  a.mark("end")
}

function Studio({shot,ready}:{shot?:Shot,ready:()=>void}) {
  const canvas = useRef<HTMLCanvasElement>(null)
  const viewer = useRef<Viewer>()
  const [clips, setClips] = useState<string[]>([])
  const [clip, select] = useState('')
  const [playing, setPlaying] = useState(false)
  const [wire, setWire] = useState(false)

  useEffect(() => {
    const node = canvas.current!
    let disposed = false
    const reduced = matchMedia('(prefers-reduced-motion: reduce)')
    const onMotion = () => { if (reduced.matches) viewer.current?.pause() }
    const view = new IntersectionObserver(([entry]) => {
      const v = viewer.current
      if (!v) return
      let previous = ''
      // Skip expensive GPU work when the poster or the finished tour is sitting idle.
      v.renderer.setAnimationLoop(entry.isIntersecting ? () => {
        const key = [v.canvas.width,v.canvas.height,v.wireframe,v.time,...v.camera.position.toArray()].join('/')
        if (v.playing || v.homing || key !== previous) {
          previous = key
          v.frame()
        }
      } : null)
    })
    const start = async () => {
      if (!node.getContext('webgl2', {alpha:true, antialias:true})) throw Error('WebGL unavailable')
      const result = await fetch('/app/Camera.glb')
      if (!result.ok) throw Error('Missing sample')
      const blob = await result.blob()
      if (disposed) return
      const v = viewer.current = new Viewer(node)
      v.renderer.setAnimationLoop(null)
      v.renderer.setPixelRatio(Math.min(2,Math.max(1,devicePixelRatio)))
      v.resize()
      v.key.shadow.mapSize.set(512, 512)
      v.key.shadow.blurSamples = 4
      v.controls.enablePan = v.controls.enableZoom = false
      v.setBand(14, 22)
      await v.load([{ name:'Camera.glb', blob }], () => {})
      if (disposed) return
      const names = v.clips.map(c => c.name)
      const focus = names.indexOf('Focus')
      v.setQueue([Math.max(0,focus)])
      v.seekRun(0)
      v.pause()
      onMotion()
      v.frame()
      ready()
      setClips(names)
      select(v.clip.name)
      setPlaying(v.playing)
      v.addEventListener('playing', () => setPlaying(v.playing))
      reduced.addEventListener('change', onMotion)
      view.observe(node)
      document.querySelector('#hint')!.textContent = 'Drag to rotate the camera, or play a clip to see the lens move.'
    }
    start().catch(() => {
      viewer.current?.renderer.setAnimationLoop(null)
      document.querySelector('#hint')!.textContent = 'Camera.glb, the animated sample included with orbit.'
    })
    return () => {
      disposed = true
      view.disconnect()
      reduced.removeEventListener('change', onMotion)
      const v = viewer.current
      if (!v) return
      v.renderer.setAnimationLoop(null)
      v.resizeObserver.disconnect()
      v.controls.dispose()
      v.clear()
      v.renderer.dispose()
    }
  }, [])

  const v = viewer.current
  useEffect(() => {
    if (!shot || !v || !clips.length) return
    if (shot.playing) { v.seekRun(0); v.play() }
    else { v.pause(); v.seekRun(0) }
    v.wireframe = shot.wire
    setWire(shot.wire)
  }, [shot?.playing, shot?.wire, clips])
  return <Window title="Camera.glb" className="orbit-window" toolbar={v && clips.length > 0 ? (
      <div className="tools">
          <button title="Reset view" aria-label="Reset view" onClick={()=>v.resetView()}><RotateCcw/></button>
          <button data-target="mesh" data-cursor="hand" title="Wireframe" aria-label="Wireframe" aria-pressed={wire} onClick={()=>{ v.wireframe=!wire; setWire(!wire) }}><Box aria-hidden={!wire}/><Grid3X3 aria-hidden={wire}/></button>
        </div>
    ) : undefined}>
    <div className="workbench">
      <div className="model" data-loaded={clips.length>0}>
        <canvas ref={canvas} aria-label="Camera 3D preview. Drag or use the left and right arrows to rotate." tabIndex={clips.length ? 0 : -1}
          onDoubleClick={() => v?.resetView()}
          onKeyDown={e => {
            if (!v || !['ArrowLeft','ArrowRight'].includes(e.key)) return
            e.preventDefault()
            const p = v.camera.position, center = v.controls.target
            p.sub(center).applyAxisAngle(v.camera.up, e.key==='ArrowLeft' ? .2 : -.2).add(center)
          }}/>
      </div>
      {clips.length > 0 && v && <>
        <div className="clips" role="group" aria-label="Camera animations">
          <button data-target="play" data-cursor="hand" aria-label={playing?'Pause':'Play'} onClick={()=>v.togglePlay()}><Pause aria-hidden={!playing}/><Play aria-hidden={playing}/></button>
          {clips.map((name,i)=><button key={name} aria-pressed={name===clip}
            onClick={()=>{ v.setQueue([i]); v.seekRun(0); v.play(); select(name) }}>{name}</button>)}
        </div>
      </>}
    </div>
  </Window>
}

function Demo() {
  const [ready,loaded] = useState(false)
  const [manual,takeOver] = useState(false)
  const stop = () => takeOver(true)
  return <div onPointerDownCapture={stop} onKeyDownCapture={stop}>
    <Stage initial={rest} poster={rest} play="once" script={ready && !manual ? tour : undefined}
    cursor={manual ? undefined : {at:{wide:{x:355,y:305},compact:{x:272,y:211}},idle:850}}
    width={660} height={426} fill compact={{below:545,width:358,height:332}}
    accent="#c2410c" greys="cool" fidelity="realistic" className="orbit-demo">
    {(shot,__,layout) => <>
      <Studio ready={()=>loaded(true)} shot={manual ? undefined : shot}/>
      {layout==='wide' && <Phone width={192} frame="pro" dark className="orbit-phone">
        <div className="phone-view" role="img" aria-label="Camera on iPhone in dark mode" />
      </Phone>}
    </>}
  </Stage></div>
}

createRoot(document.getElementById('demo')!).render(<Demo/>)
