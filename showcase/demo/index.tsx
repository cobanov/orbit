import { useEffect, useRef, useState } from 'react'
import { createRoot } from 'react-dom/client'
import { Pause, Play, RotateCcw, Box, Grid3X3 } from 'lucide-react'
import { Stage } from '../kit/stage'
import { Window } from '../kit/window'
import { Phone } from '../kit/phone'
import { Viewer } from '../../desktop/src/viewer.js'
import './orbit.css'

function Studio() {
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
      if (v) v.renderer.setAnimationLoop(entry.isIntersecting ? () => v.frame() : null)
    })
    const start = async () => {
      if (!node.getContext('webgl2', {alpha:true, antialias:true})) throw Error('WebGL unavailable')
      const result = await fetch('/app/Robot.glb')
      if (!result.ok) throw Error('Missing sample')
      const blob = await result.blob()
      if (disposed) return
      const v = viewer.current = new Viewer(node)
      v.renderer.setAnimationLoop(null)
      v.renderer.setPixelRatio(Math.min(2,Math.max(1.5,devicePixelRatio)))
      v.resize()
      v.key.shadow.mapSize.set(768, 768)
      v.key.shadow.blurSamples = 6
      v.controls.enablePan = v.controls.enableZoom = false
      v.setBand(10, 16)
      await v.load([{ name:'Robot.glb', blob }], () => {})
      if (disposed) return
      const names = v.clips.map(c => c.name)
      const wave = names.indexOf('Wave')
      v.setQueue([Math.max(0,wave)])
      v.seekRun(v.clip.duration * .4)
      onMotion()
      v.frame()
      setClips(names)
      select(v.clip.name)
      setPlaying(v.playing)
      v.addEventListener('playing', () => setPlaying(v.playing))
      reduced.addEventListener('change', onMotion)
      view.observe(node)
      document.querySelector('#hint')!.textContent = 'Drag the robot to turn it. Choose a clip to see it move.'
    }
    start().catch(() => {
      viewer.current?.renderer.setAnimationLoop(null)
      document.querySelector('#hint')!.textContent = 'Robot.glb, the animated sample included with orbit.'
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
  return <Window title="Robot.glb" className="orbit-window" toolbar={v && clips.length > 0 ? (
      <div className="tools">
          <button title="Reset view" aria-label="Reset view" onClick={()=>v.resetView()}><RotateCcw/></button>
          <button title="Wireframe" aria-label="Wireframe" aria-pressed={wire} onClick={()=>{ v.wireframe=!wire; setWire(!wire) }}>{wire?<Box/>:<Grid3X3/>}</button>
        </div>
    ) : undefined}>
    <div className="workbench">
      <div className="model" data-loaded={clips.length>0}>
        <canvas ref={canvas} aria-label="Robot 3D preview. Drag or use the left and right arrows to rotate." tabIndex={clips.length ? 0 : -1}
          onDoubleClick={() => v?.resetView()}
          onKeyDown={e => {
            if (!v || !['ArrowLeft','ArrowRight'].includes(e.key)) return
            e.preventDefault()
            const p = v.camera.position, center = v.controls.target
            p.sub(center).applyAxisAngle(v.camera.up, e.key==='ArrowLeft' ? .2 : -.2).add(center)
          }}/>
      </div>
      {clips.length > 0 && v && <>
        <div className="clips" role="group" aria-label="Robot animations">
          <button aria-label={playing?'Pause':'Play'} onClick={()=>v.togglePlay()}>{playing?<Pause/>:<Play/>}</button>
          {clips.map((name,i)=><button key={name} aria-pressed={name===clip}
            onClick={()=>{ v.setQueue([i]); v.seekRun(0); v.play(); select(name) }}>{name}</button>)}
        </div>
      </>}
    </div>
  </Window>
}

function Demo() {
  return <Stage width={660} height={426} fill compact={{below:545,width:358,height:332}}
    accent="#c2410c" greys="cool" fidelity="realistic" className="orbit-demo">
    {(_,__,layout) => <>
      <Studio/>
      {layout==='wide' && <Phone width={192} frame="pro" dark className="orbit-phone">
        <div className="phone-view" role="img" aria-label="Robot on iPhone in dark mode" />
      </Phone>}
    </>}
  </Stage>
}

createRoot(document.getElementById('demo')!).render(<Demo/>)
