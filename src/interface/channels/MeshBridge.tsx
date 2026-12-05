/**
 * e7: channel mesh bridge. Rendered inside every server text channel; when the
 * channel has networking enabled, the desktop sidecar joins on entry and leaves
 * on exit. Browsers only see the status strip and can use the settings page.
 */
import { Show, createSignal, onCleanup, onMount } from "solid-js";
import { useClient } from "@revolt/client";
import { Symbol } from "@revolt/ui/components/utils/Symbol";
import { styled } from "styled-system/jsx";

type Http = {
  get: (path: string) => Promise<unknown>;
  put: (path: string, body: unknown) => Promise<unknown>;
};

type MeshInfo = {
  status: string;
  region: string;
  node: { name: string; health: string };
  my_ip?: string;
};

type Sidecar =
  | {
      state: "idle" | "preparing" | "connecting" | "online" | "offline" | "error";
      version?: string;
      detail?: string;
      virtualIp?: string;
    }
  | undefined;

const nativeRooms = () => window.native?.rooms;

const Bar = styled("div", {
  base: {
    display: "flex",
    alignItems: "center",
    gap: "8px",
    padding: "4px 14px",
    fontSize: "12px",
    color: "var(--md-sys-color-on-surface-variant)",
    background: "var(--md-sys-color-surface-container)",
    borderBottom: "1px solid var(--md-sys-color-outline-variant)",
    flexShrink: 0,
  },
});
const Dot = styled("span", {
  base: {
    display: "inline-block",
    width: "8px",
    height: "8px",
    borderRadius: "50%",
    background: "var(--md-sys-color-outline)",
  },
  variants: {
    state: {
      online: { background: "var(--md-sys-color-primary)" },
      connecting: { background: "#f9a825" },
      offline: { background: "var(--md-sys-color-error)" },
      idle: { background: "var(--md-sys-color-outline)" },
    },
  },
});

const stateLabel = (st: string) =>
  ({ idle: "未连接", preparing: "准备中", connecting: "连接中", online: "在线", offline: "已断开", error: "错误" })[st] ?? st;

export function MeshBridge(props: { channelId: string }) {
  const client = useClient();
  const api = () => client().api as unknown as Http;
  const [mesh, setMesh] = createSignal<MeshInfo>();
  const [st, setSt] = createSignal<Sidecar>();
  let heartbeat: number | undefined;
  let refresh: number | undefined;

  const sendHeartbeat = (state: string, ip?: string) =>
    api()
      .put(`/channels/${props.channelId}/mesh/heartbeat`, { state, virtual_ip: ip })
      .catch(() => {});

  onMount(async () => {
    try {
      const info = (await api().get(`/channels/${props.channelId}/mesh`)) as MeshInfo;
      if (info?.status !== "active") return;
      setMesh(info);
      if (nativeRooms()) {
        nativeRooms()!.onStatus((s) => {
          const sc = s as Sidecar;
          setSt(sc);
          const label =
            sc.state === "online" ? "online" : sc.state === "connecting" || sc.state === "preparing" ? "connecting" : "offline";
          void sendHeartbeat(label, sc.virtualIp);
        });
        try {
          const bundle = (await api().get(`/channels/${props.channelId}/mesh/bundle`)) as {
            easytier?: { ipv4?: string };
          };
          await nativeRooms()!.join(bundle);
        } catch (error) {
          setSt({ state: "error", detail: String(error).slice(0, 160) });
        }
        heartbeat = window.setInterval(() => {
          const sc = st();
          if (!sc) return;
          const label =
            sc.state === "online" ? "online" : sc.state === "connecting" || sc.state === "preparing" ? "connecting" : "offline";
          void sendHeartbeat(label, sc.virtualIp);
        }, 30000);
        refresh = window.setInterval(() => {
          void api()
            .get(`/channels/${props.channelId}/mesh`)
            .then((i) => setMesh(i as MeshInfo))
            .catch(() => {});
        }, 15000);
      }
    } catch {
      // channel has no mesh (or no permission): nothing to do
    }
  });

  onCleanup(() => {
    if (heartbeat) window.clearInterval(heartbeat);
    if (refresh) window.clearInterval(refresh);
    if (nativeRooms()) {
      void nativeRooms()!.leave();
      void sendHeartbeat("offline");
    }
  });

  const dotState = () =>
    st()?.state === "online"
      ? "online"
      : st()?.state === "connecting" || st()?.state === "preparing"
        ? "connecting"
        : st()?.state === "error" || st()?.state === "offline"
          ? "offline"
          : "idle";

  return (
    <Show when={mesh()}>
      <Bar>
        <Symbol size={16}>lan</Symbol>
        <span>
          组网 · {mesh()!.region} · {mesh()!.node.name}
        </span>
        <Show when={nativeRooms()}>
          <Dot state={dotState() as "online" | "connecting" | "offline" | "idle"} />
          <span>
            {stateLabel(st()?.state ?? "idle")}
            <Show when={st()?.virtualIp}>{" · " + st()!.virtualIp}</Show>
            <Show when={!st()?.virtualIp && mesh()?.my_ip}>{" · " + mesh()!.my_ip}</Show>
          </span>
          <Show when={st()?.detail}>
            <span style={{ color: "var(--md-sys-color-error)" }}>{st()!.detail}</span>
          </Show>
        </Show>
        <Show when={!nativeRooms()}>
          <span>浏览器无法直接组网，请使用桌面端</span>
        </Show>
      </Bar>
    </Show>
  );
}
