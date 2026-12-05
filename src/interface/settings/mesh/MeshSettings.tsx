/**
 * e7: 组网 settings page — sidecar status, logs, runtime registry.
 */
import { Show, createSignal, onCleanup, onMount } from "solid-js";
import { useClient } from "@revolt/client";
import { Button, Category, Column, Keyword, Symbol } from "@revolt/ui";
import { styled } from "styled-system/jsx";

type Http = { get: (path: string) => Promise<unknown> };
type RuntimeEntry = { name: string; platform: string; version: string; kind: string };
type SidecarLog = {
  state: string;
  version?: string;
  detail?: string;
  virtualIp?: string;
  log: string[];
};

const Log = styled("pre", {
  base: {
    fontSize: "12px",
    whiteSpace: "pre-wrap",
    wordBreak: "break-all",
    userSelect: "text",
    background: "var(--md-sys-color-surface-container-high)",
    padding: "12px",
    borderRadius: "10px",
    maxHeight: "320px",
    overflow: "auto",
    margin: 0,
  },
});

const nativeRooms = () => window.native?.rooms;

export function MeshSettings() {
  const client = useClient();
  const [status, setStatus] = createSignal<SidecarLog>();
  const [runtimes, setRuntimes] = createSignal<RuntimeEntry[]>();
  let timer: number | undefined;

  async function refresh() {
    if (nativeRooms()) setStatus((await nativeRooms()!.status()) as SidecarLog);
    try {
      const list = (await (client().api as unknown as Http).get("/e7/runtime/manifest")) as RuntimeEntry[];
      setRuntimes(list);
    } catch {
      setRuntimes([]);
    }
  }
  onMount(() => {
    void refresh();
    timer = window.setInterval(() => {
      if (nativeRooms()) void nativeRooms()!.status().then((s) => setStatus(s as SidecarLog));
    }, 5000);
  });
  onCleanup(() => window.clearInterval(timer));

  return (
    <Column gap="lg">
      <Category>
        <Symbol size={20}>lan</Symbol>
        组网状态
      </Category>
      <Show
        when={nativeRooms()}
        fallback={
          <p style={{ color: "var(--md-sys-color-on-surface-variant)" }}>
            当前在浏览器里运行。组网需要桌面端：进入开启了组网的频道时会自动连接。
          </p>
        }
      >
        <Keyword>
          状态：{status()?.state ?? "未知"}
          <Show when={status()?.version}> · EasyTier {status()!.version}</Show>
          <Show when={status()?.virtualIp}> · IP {status()!.virtualIp}</Show>
          <Show when={status()?.detail}> · {status()!.detail}</Show>
        </Keyword>
        <Button variant="tonal" onPress={refresh}>
          刷新状态
        </Button>
        <Category>
          <Symbol size={20}>terminal</Symbol>
          sidecar 日志
        </Category>
        <Log>{status()?.log?.join("\n") ?? "（暂无日志）"}</Log>
      </Show>

      <Category>
        <Symbol size={20}>cloud_download</Symbol>
        运行时（服务器登记）
      </Category>
      <Show when={runtimes()} fallback={<p>加载中…</p>}>
        <Keyword>
          {runtimes()!
            .map((r) => `${r.name} · ${r.platform} · v${r.version} · ${r.kind}`)
            .join("　｜　") || "服务器还没有登记运行时"}
        </Keyword>
      </Show>
      <p style={{ color: "var(--md-sys-color-on-surface-variant)", fontSize: "13px" }}>
        桌面端进入组网频道时会自动下载并校验（sha256）对应平台的运行时；Linux 首次使用需要确认一次提权（setcap）。
      </p>
    </Column>
  );
}
