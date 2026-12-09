import type { Config } from "tailwindcss";

const config: Config = {
  content: [
    "./pages/**/*.{js,ts,jsx,tsx,mdx}",
    "./components/**/*.{js,ts,jsx,tsx,mdx}",
    "./app/**/*.{js,ts,jsx,tsx,mdx}",
  ],
  theme: {
    extend: {
      colors: {
        brand: {
          bg:             "#0B1220",
          surface:        "#121E32",
          surfaceVariant: "#1A2940",
          primary:        "#2563EB",
          accent:         "#F97316",
          border:         "#2A3B53",
          textPrimary:    "#F8FAFC",
          textSecondary:  "#AAB9CE",
          success:        "#22C55E",
          error:          "#EF4444",
          warning:        "#F59E0B",
        },
      },
      fontFamily: {
        syne:   ["Syne", "sans-serif"],
        dm:     ["DM Sans", "sans-serif"],
      },
    },
  },
  plugins: [],
};
export default config;
