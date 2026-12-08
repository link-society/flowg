import { v4 as uuidv4 } from 'uuid'

import React, {
  DragEventHandler,
  useCallback,
  useEffect,
  useMemo,
  useState,
} from 'react'
import { flushSync } from 'react-dom'
import { useTranslation } from 'react-i18next'

import AccountTreeIcon from '@mui/icons-material/AccountTree'

import {
  Background,
  ControlButton,
  Controls,
  type Edge,
  type KeyCode,
  type Node,
  type OnConnect,
  type OnEdgesChange,
  type OnNodesChange,
  ReactFlow,
  addEdge,
  useReactFlow,
} from '@xyflow/react'

import { useColorMode } from '@/theme'

import PipelineModel from '@/lib/models/PipelineModel'
import { PipelineTrace } from '@/lib/models/PipelineTrace.ts'

import PipelineEditorHooksProvider from '@/components/PipelineEditorHooksProvider/component'
import { PIPELINE_NODE_DRAG_HANDLE_SELECTOR } from '@/components/PipelineNodeCard/styles'
import PipelineNodeConfigDrawer from '@/components/PipelineNodeConfigDrawer/component'
import PipelineNodeForwarder from '@/components/PipelineNodeForwarder/component'
import PipelineNodeMetric from '@/components/PipelineNodeMetric/component'
import PipelineNodePipeline from '@/components/PipelineNodePipeline/component'
import PipelineNodeRouter from '@/components/PipelineNodeRouter/component'
import PipelineNodeSource from '@/components/PipelineNodeSource/component'
import PipelineNodeSwitch from '@/components/PipelineNodeSwitch/component'
import PipelineNodeTransformer from '@/components/PipelineNodeTransformer/component'

import { getLayoutedNodes } from './layout'
import { FlowCanvasWrap, FlowRoot } from './styles'

type ShortcutMap = {
  deleteKeyCode: KeyCode
  selectionKeyCode: KeyCode
  panActivationKeyCode: KeyCode
  multiSelectionKeyCode: KeyCode
  zoomActivationKeyCode: KeyCode
}

const shortcuts: ShortcutMap = {
  deleteKeyCode: ['Backspace', 'Delete'],
  selectionKeyCode: 'Shift',
  panActivationKeyCode: 'Space',
  multiSelectionKeyCode: ['Meta', 'Control'],
  zoomActivationKeyCode: ['Meta', 'Control'],
}

type PipelineEditorFlowProps = Readonly<{
  flow: PipelineModel
  onFlowChange: (flow: PipelineModel) => void
  pipelineTrace: PipelineTrace | null
}>

export const PipelineEditorFlow: React.FC<PipelineEditorFlowProps> = ({
  flow,
  onFlowChange,
  pipelineTrace,
}) => {
  const { t } = useTranslation()
  const { screenToFlowPosition, fitView } = useReactFlow()
  const { mode: colorMode } = useColorMode()

  const nodeTypes = useMemo(
    () => ({
      source: PipelineNodeSource,
      transform: PipelineNodeTransformer,
      switch: PipelineNodeSwitch,
      pipeline: PipelineNodePipeline,
      forwarder: PipelineNodeForwarder,
      router: PipelineNodeRouter,
      metric: PipelineNodeMetric,
    }),
    []
  )

  const [nodes, setNodes] = useState<Node[]>(() => {
    const initialNodes = flow.nodes.map((node) => {
      if (node.type === 'source') {
        node.deletable = false
      }
      node.dragHandle = PIPELINE_NODE_DRAG_HANDLE_SELECTOR

      return node
    })

    return flow.hasLayout
      ? initialNodes
      : getLayoutedNodes(initialNodes, flow.edges)
  })

  const [edges, setEdges] = useState<Edge[]>(flow.edges)

  useEffect(() => {
    const initialNodes = flow.nodes
    const initialEdges = flow.edges

    setNodes((oldNodes) => {
      const oldNodesById = oldNodes.reduce<{ [key: string]: Node }>(
        (acc, node) => {
          acc[node.id] = node
          return acc
        },
        {}
      )

      const nextNodes = initialNodes.map((node: Node) => {
        const oldNode = oldNodesById[node.id]
        if (oldNode !== undefined && oldNode.measured) {
          node.measured = oldNode.measured
        }
        node.dragHandle = PIPELINE_NODE_DRAG_HANDLE_SELECTOR

        return node
      })

      return flow.hasLayout
        ? nextNodes
        : getLayoutedNodes(nextNodes, initialEdges)
    })
    setEdges(initialEdges)
  }, [flow])

  useEffect(() => {
    setNodes(
      nodes.map((node) => ({
        ...node,
        data: {
          ...node.data,
          traces:
            pipelineTrace?.filter((trace) => trace.nodeID == node.id) ?? null,
        },
      }))
    )
  }, [pipelineTrace])

  useEffect(() => {
    onFlowChange({ hasLayout: true, nodes, edges })
  }, [nodes, edges])

  const onNodesChange: OnNodesChange = (changes) =>
    setNodes((nds) => changes.applyTo(nds))

  const onEdgesChange: OnEdgesChange = (changes) =>
    setEdges((eds) => changes.applyTo(eds))

  const onConnect: OnConnect = (conn) => setEdges((eds) => addEdge(conn, eds))

  const onLayout = useCallback(() => {
    flushSync(() => {
      setNodes((nds) => getLayoutedNodes(nds, edges))
    })
    fitView()
  }, [edges, fitView])

  const onDragOver: DragEventHandler<HTMLDivElement> = (event) => {
    event.preventDefault()
    event.dataTransfer.dropEffect = 'move'
  }

  const onDrop: DragEventHandler<HTMLDivElement> = useCallback(
    (event) => {
      event.preventDefault()

      const itemToNodeMap = {
        transformer: 'transform',
        stream: 'router',
        forwarder: 'forwarder',
        pipeline: 'pipeline',
        switch: 'switch',
        metric: 'metric',
      }
      const itemType = event.dataTransfer.getData(
        'item-type'
      ) as keyof typeof itemToNodeMap
      const dndNodeType = itemToNodeMap[itemType]

      if (!dndNodeType) {
        return
      }

      const type = dndNodeType
      const position = screenToFlowPosition({
        x: event.clientX,
        y: event.clientY,
      })

      setNodes((nds) => {
        const newNode = {
          id: `node-${uuidv4()}`,
          type,
          position,
          data: {},
          dragHandle: PIPELINE_NODE_DRAG_HANDLE_SELECTOR,
        }

        switch (type) {
          case 'transform':
            newNode.data = { transformer: event.dataTransfer.getData('item') }
            break

          case 'router':
            newNode.data = { stream: event.dataTransfer.getData('item') }
            break

          case 'forwarder':
            newNode.data = { forwarder: event.dataTransfer.getData('item') }
            break

          case 'pipeline':
            newNode.data = { pipeline: event.dataTransfer.getData('item') }
            break
        }

        return [...nds, newNode]
      })
    },
    [screenToFlowPosition]
  )

  return (
    <FlowRoot>
      <PipelineEditorHooksProvider value={{ setNodes }}>
        <FlowCanvasWrap>
          <ReactFlow
            forceColorMode={colorMode}
            nodeTypes={nodeTypes}
            nodes={nodes}
            edges={edges}
            onNodesChange={onNodesChange}
            onEdgesChange={onEdgesChange}
            onConnect={onConnect}
            onDrop={onDrop}
            onDragOver={onDragOver}
            fitView
            snapToGrid
            selectNodesOnDrag={false}
            defaultEdgeOptions={{ animated: true, type: 'smoothstep' }}
            {...shortcuts}
          >
            <Background />
            <Controls>
              <ControlButton
                onClick={onLayout}
                title={t('components.pipelineEditorFlow.autoLayout')}
              >
                <AccountTreeIcon />
              </ControlButton>
            </Controls>
          </ReactFlow>
        </FlowCanvasWrap>

        <PipelineNodeConfigDrawer />
      </PipelineEditorHooksProvider>
    </FlowRoot>
  )
}

export default PipelineEditorFlow
