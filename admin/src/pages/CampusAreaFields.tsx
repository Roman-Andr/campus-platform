import { MenuItem, TextField } from '@mui/material';
import { useTranslate } from 'react-admin';
import type { AreaKind } from '../api/affiliations';

interface Option {
  id: string;
  name: string;
}

interface CampusAreaFieldsProps {
  values: { city: string; kind: AreaKind; area: string };
  cities: readonly Option[] | undefined;
  places: readonly Option[] | undefined;
  areaDisabled: boolean;
  idPrefix?: string;
  labelPrefix: 'app.communities' | 'app.officialLists';
  kindLabelPrefix?: 'app.affiliations.kind';
  onCityChange: (city: string) => void;
  onKindChange: (kind: AreaKind) => void;
  onAreaChange: (area: string) => void;
}

export function CampusAreaFields(props: CampusAreaFieldsProps) {
  const t = useTranslate();
  const { idPrefix, labelPrefix, kindLabelPrefix = labelPrefix, values } = props;
  const select = (
    name: 'city' | 'kind' | 'area',
    value: string,
    choices: readonly Option[] | undefined,
    change: (value: string) => void,
    disabled?: boolean,
  ) => (
    <TextField
      id={idPrefix ? `${idPrefix}-${name}` : undefined}
      select
      label={t(`${labelPrefix}.${name}`)}
      value={value}
      disabled={disabled}
      onChange={(event) => {
        change(event.target.value);
      }}
    >
      {choices?.map((item) => (
        <MenuItem key={item.id} value={item.id}>
          {item.name}
        </MenuItem>
      ))}
    </TextField>
  );

  return (
    <>
      {select('city', values.city, props.cities, props.onCityChange)}
      {select(
        'kind',
        values.kind,
        (['dormitory', 'faculty'] as const).map((id) => ({
          id,
          name: t(`${kindLabelPrefix}.${id}`),
        })),
        (value) => {
          props.onKindChange(value as AreaKind);
        },
      )}
      {select('area', values.area, props.places, props.onAreaChange, props.areaDisabled)}
    </>
  );
}
