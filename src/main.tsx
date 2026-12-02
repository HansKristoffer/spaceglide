import { StrictMode } from "react";
import { createRoot } from "react-dom/client";
import { followSystemTheme } from "@hanskristoffer/taurio/runtime";
import App from "./App.tsx";
import "./styles.css";

followSystemTheme();

createRoot(document.getElementById("root")!).render(
  <StrictMode>
    <App />
  </StrictMode>,
);
