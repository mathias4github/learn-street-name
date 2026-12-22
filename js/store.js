// Persistence in localStorage: everything stays on the device, no accounts.
const INDEX = 'lsn.areas';
const read = (key, fallback) => {
  try {
    return JSON.parse(localStorage.getItem(key)) ?? fallback;
  } catch {
    return fallback;
  }
};
const write = (key, value) => localStorage.setItem(key, JSON.stringify(value));

export const listAreas = () => read(INDEX, []);
export const getArea = (def) => read('lsn.area.' + def, null);
export const getProgress = (def) => read('lsn.srs.' + def, {});
export const setProgress = (def, state) => write('lsn.srs.' + def, state);
export const getSettings = () => read('lsn.settings', { typing: false });
export const setSettings = (s) => write('lsn.settings', s);

export function saveArea(area) {
  write('lsn.area.' + area.def, area);
  const index = listAreas().filter((a) => a.def !== area.def);
  index.push({ def: area.def, name: area.name, count: area.streets.length });
  write(INDEX, index);
}

export function deleteArea(def) {
  localStorage.removeItem('lsn.area.' + def);
  localStorage.removeItem('lsn.srs.' + def);
  write(INDEX, listAreas().filter((a) => a.def !== def));
}
