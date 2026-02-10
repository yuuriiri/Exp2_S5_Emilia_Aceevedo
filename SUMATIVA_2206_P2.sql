-- ================================================================
-- Utilicé el año 2025, porque el 2021 (el año que tenía el ejemplo de la guía..
-- No tenía más que solo una fila. 

-- 1. Eliminar la PK existente
ALTER TABLE detalle_aporte_sbif
DROP CONSTRAINT pk_det_aporte_sbif;

-- 2. Crear la PK correcta (nivel cuota)
ALTER TABLE detalle_aporte_sbif
ADD CONSTRAINT pk_det_aporte_sbif
PRIMARY KEY (
    numrun,
    nro_tarjeta,
    nro_transaccion,
    fecha_transaccion
);

TRUNCATE TABLE detalle_aporte_sbif;
TRUNCATE TABLE resumen_aporte_sbif;

--
SET SERVEROUTPUT ON

VARIABLE b_periodo NUMBER
EXEC :b_periodo := 2025;

DECLARE
    --------------------------------------------------------------------
    -- PERÍODO A PROCESAR
    --------------------------------------------------------------------
    v_periodo NUMBER := :b_periodo;

    --------------------------------------------------------------------
    -- REGISTRO DETALLE (POR CUOTA)
    --------------------------------------------------------------------
    TYPE r_detalle IS RECORD (
        numrun              cliente.numrun%TYPE,
        dvrun               cliente.dvrun%TYPE,
        nro_tarjeta         tarjeta_cliente.nro_tarjeta%TYPE,
        nro_transaccion     transaccion_tarjeta_cliente.nro_transaccion%TYPE,
        fecha_venc_cuota    cuota_transac_tarjeta_cliente.fecha_venc_cuota%TYPE,
        tipo_transaccion    tipo_transaccion_tarjeta.nombre_tptran_tarjeta%TYPE,
        monto_cuota         cuota_transac_tarjeta_cliente.valor_cuota%TYPE
    );

    v_reg r_detalle;

    --------------------------------------------------------------------
    -- CURSOR DETALLE (USA CUOTAS)
    --------------------------------------------------------------------
    CURSOR c_detalle IS
        SELECT
            c.numrun,
            c.dvrun,
            tc.nro_tarjeta,
            t.nro_transaccion,
            cu.fecha_venc_cuota,
            tt.nombre_tptran_tarjeta,
            cu.valor_cuota
        FROM cliente c
        JOIN tarjeta_cliente tc
            ON c.numrun = tc.numrun
        JOIN transaccion_tarjeta_cliente t
            ON tc.nro_tarjeta = t.nro_tarjeta
        JOIN cuota_transac_tarjeta_cliente cu
            ON t.nro_tarjeta = cu.nro_tarjeta
           AND t.nro_transaccion = cu.nro_transaccion
        JOIN tipo_transaccion_tarjeta tt
            ON t.cod_tptran_tarjeta = tt.cod_tptran_tarjeta
        WHERE EXTRACT(YEAR FROM cu.fecha_venc_cuota) = v_periodo
          AND UPPER(tt.nombre_tptran_tarjeta) LIKE '%AVANCE%'
        ORDER BY cu.fecha_venc_cuota, c.numrun;

    --------------------------------------------------------------------
    -- CURSOR RESUMEN
    --------------------------------------------------------------------
    CURSOR c_resumen (p_mes_anno VARCHAR2, p_tipo VARCHAR2) IS
    SELECT
        SUM(monto_transaccion),
        SUM(aporte_sbif)
    FROM detalle_aporte_sbif
    WHERE TO_CHAR(fecha_transaccion,'MMYYYY') = p_mes_anno
      AND tipo_transaccion = p_tipo;


    --------------------------------------------------------------------
    -- VARIABLES
    --------------------------------------------------------------------
    v_porcentaje       NUMBER;
    v_aporte           NUMBER;
    v_total            NUMBER := 0;
    v_contador         NUMBER := 0;
    v_monto_resumen    NUMBER;
    v_aporte_resumen   NUMBER;

    e_error_contador EXCEPTION;

BEGIN
    --------------------------------------------------------------------
    -- LIMPIEZA
    --------------------------------------------------------------------
    EXECUTE IMMEDIATE 'TRUNCATE TABLE detalle_aporte_sbif';
    EXECUTE IMMEDIATE 'TRUNCATE TABLE resumen_aporte_sbif';

    --------------------------------------------------------------------
    -- TOTAL A PROCESAR (VALIDACIÓN)
    --------------------------------------------------------------------
    SELECT COUNT(*)
    INTO v_total
    FROM cuota_transac_tarjeta_cliente cu
    JOIN transaccion_tarjeta_cliente t
      ON cu.nro_tarjeta = t.nro_tarjeta
     AND cu.nro_transaccion = t.nro_transaccion
    JOIN tipo_transaccion_tarjeta tt
      ON t.cod_tptran_tarjeta = tt.cod_tptran_tarjeta
    WHERE EXTRACT(YEAR FROM cu.fecha_venc_cuota) = v_periodo
      AND UPPER(tt.nombre_tptran_tarjeta) LIKE '%AVANCE%';

    --------------------------------------------------------------------
    -- PROCESO DETALLE
    --------------------------------------------------------------------
    OPEN c_detalle;
    LOOP
        FETCH c_detalle INTO v_reg;
        EXIT WHEN c_detalle%NOTFOUND;

        BEGIN
            SELECT porc_aporte_sbif
            INTO v_porcentaje
            FROM tramo_aporte_sbif
            WHERE v_reg.monto_cuota
                  BETWEEN tramo_inf_av_sav AND tramo_sup_av_sav;
        EXCEPTION
            WHEN NO_DATA_FOUND THEN
                v_porcentaje := 0;
        END;

        v_aporte := ROUND(v_reg.monto_cuota * v_porcentaje / 100);

        INSERT INTO detalle_aporte_sbif (
            numrun,
            dvrun,
            nro_tarjeta,
            nro_transaccion,
            fecha_transaccion,
            tipo_transaccion,
            monto_transaccion,
            aporte_sbif
        ) VALUES (
            v_reg.numrun,
            v_reg.dvrun,
            v_reg.nro_tarjeta,
            v_reg.nro_transaccion,
            v_reg.fecha_venc_cuota,
            v_reg.tipo_transaccion,
            v_reg.monto_cuota,
            v_aporte
        );

        v_contador := v_contador + 1;
    END LOOP;
    CLOSE c_detalle;

    --------------------------------------------------------------------
    -- VALIDACIÓN
    --------------------------------------------------------------------
    IF v_contador <> v_total THEN
        RAISE e_error_contador;
    END IF;

    --------------------------------------------------------------------
    -- RESUMEN MENSUAL
    --------------------------------------------------------------------
    FOR r IN (
        SELECT DISTINCT
            TO_CHAR(fecha_transaccion,'MMYYYY') mes_anno,
            tipo_transaccion
        FROM detalle_aporte_sbif
    ) LOOP
        OPEN c_resumen(r.mes_anno, r.tipo_transaccion);
        FETCH c_resumen INTO v_monto_resumen, v_aporte_resumen;
        CLOSE c_resumen;

        INSERT INTO resumen_aporte_sbif VALUES (
            r.mes_anno,
            r.tipo_transaccion,
            v_monto_resumen,
            v_aporte_resumen
        );
    END LOOP;

    COMMIT;
    DBMS_OUTPUT.PUT_LINE('Proceso ejecutado correctamente. Registros: ' || v_contador);

EXCEPTION
    WHEN e_error_contador THEN
        ROLLBACK;
        DBMS_OUTPUT.PUT_LINE('Error: diferencia entre total y procesados.');

    WHEN OTHERS THEN
        ROLLBACK;
        DBMS_OUTPUT.PUT_LINE('Error inesperado: ' || SQLERRM);
END;
/

-- ===== CONSULTAS SELECT =====

-- TABLA DETALLE_APORTE_SBIF 
SELECT *
FROM detalle_aporte_sbif
ORDER BY nro_transaccion ASC;

-- TABLA RESUMEN_APORTE_SBIF
SELECT *
FROM resumen_aporte_sbif
ORDER BY mes_anno, tipo_transaccion;

-- ================================================================

