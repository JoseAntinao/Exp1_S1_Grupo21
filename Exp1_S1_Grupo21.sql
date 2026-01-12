
/* ===========================================================================
   CASO 1: PROGRAMA DE BENEFICIOS "TODOSUMA"


    /* Declaración de variables utilizando el atributo %TYPE para mantener 
       compatibilidad con la estructura de las tablas */
    v_run_cliente       NUMBER := 21242003; -- RUN ingresado de forma paramétrica 
    v_nro_cliente       cliente.nro_cliente%TYPE;
    v_nombre_completo   VARCHAR2(200);
    v_tipo_cliente      tipo_cliente.nombre_tipo_cliente%TYPE;
    
    -- Variables para el procesamiento de montos y beneficios
    v_monto_total_solic NUMBER;
    v_pesos_todosuma    NUMBER;
    v_beneficio_base    NUMBER := 1200; -- Beneficio base por cada $100.000
    v_anno_anterior     NUMBER;

BEGIN
    /* Determinación dinámica del año anterior */
    v_anno_anterior := EXTRACT(YEAR FROM SYSDATE) - 1;

    /* Limpieza: elimina registros previos del cliente para 
       evitar errores de clave primaria en ejecuciones múltiples */
    DELETE FROM cliente_todosuma WHERE run_cliente = TO_CHAR(v_run_cliente);
    COMMIT; 

    /* Recuperación de datos: SELECT con JOIN para obtener información del 
       cliente y la sumatoria de sus créditos en el año anterior */
    SELECT c.nro_cliente, 
           c.pnombre || ' ' || c.appaterno,
           tc.nombre_tipo_cliente,
           SUM(cc.monto_solicitado)
      INTO v_nro_cliente, v_nombre_completo, v_tipo_cliente, v_monto_total_solic
      FROM cliente c
      JOIN tipo_cliente tc ON c.cod_tipo_cliente = tc.cod_tipo_cliente
      JOIN credito_cliente cc ON c.nro_cliente = cc.nro_cliente
     WHERE c.numrun = v_run_cliente
       AND EXTRACT(YEAR FROM cc.fecha_solic_cred) = v_anno_anterior
     GROUP BY c.nro_cliente, c.pnombre, c.appaterno, tc.nombre_tipo_cliente;

    /* Lógica de Tramos: Estructura condicional para determinar el 
       incentivo extra según el monto total solicitado */
    IF v_monto_total_solic < 1000000 THEN
        v_pesos_todosuma := v_beneficio_base + 100; -- Tramo menor a 1M 
    ELSIF v_monto_total_solic BETWEEN 1000000 AND 3000000 THEN
        v_pesos_todosuma := v_beneficio_base + 300; -- Tramo entre 1M y 3M 
    ELSE
        v_pesos_todosuma := v_beneficio_base + 550; -- Tramo mayor a 3M 
    END IF;

    /* Almacenamiento: Inserción del resultado final en la tabla de 
       informe para la SBIF */
    INSERT INTO cliente_todosuma (
        nro_cliente, run_cliente, nombre_cliente, tipo_cliente, 
        monto_solic_creditos, monto_pesos_todosuma
    ) VALUES (
        v_nro_cliente, TO_CHAR(v_run_cliente), v_nombre_completo, 
        v_tipo_cliente, v_monto_total_solic, v_pesos_todosuma
    );

    COMMIT; 
    
    DBMS_OUTPUT.PUT_LINE('PROCESADO EXITOSAMENTE: ' || v_nombre_completo);

EXCEPTION
    WHEN NO_DATA_FOUND THEN
        -- Control de error cuando el cliente no existe o no tiene créditos 
        DBMS_OUTPUT.PUT_LINE('AVISO: No se encontraron créditos en el año ' || v_anno_anterior);
    WHEN OTHERS THEN
        -- Captura de cualquier otro error imprevisto
        DBMS_OUTPUT.PUT_LINE('ERROR: ' || SQLERRM);
END;
/

/* ===========================================================================
   CASO 2: ESTRATEGIA DE POSTERGACIÓN DE CUOTAS */

-- Definición de Variables BIND para parámetros de entrada 
VARIABLE b_nro_cliente NUMBER;
VARIABLE b_solic_credito NUMBER;
VARIABLE b_cant_postergada NUMBER;

-- Ejecución de parámetros para el caso de prueba seleccionado 
EXEC :b_nro_cliente := 13; 
EXEC :b_solic_credito := 2004;
EXEC :b_cant_postergada := 1;

DECLARE
    /* Variables con atributo %TYPE para referenciar columnas de la tabla cuotas */
    v_valor_ultima_cuota  cuota_credito_cliente.valor_cuota%TYPE;
    v_nro_ultima_cuota    cuota_credito_cliente.nro_cuota%TYPE;
    v_fecha_ultima_cuota  cuota_credito_cliente.fecha_venc_cuota%TYPE;
    v_cod_credito         credito.cod_credito%TYPE;
    
    -- Variables para cálculos de interés y fechas
    v_interes_aplicar     NUMBER := 0;
    v_nuevo_valor_cuota   NUMBER;
    v_cant_creditos_prev  NUMBER;
    v_anno_anterior       NUMBER;

BEGIN
    -- Identificación dinámica del año de proceso 
    v_anno_anterior := EXTRACT(YEAR FROM SYSDATE) - 1;

    /* A. Obtención de datos del crédito: Recupera el estado de la última 
       cuota original para usarla como base */
    SELECT MAX(nro_cuota) INTO v_nro_ultima_cuota
      FROM cuota_credito_cliente WHERE nro_solic_credito = :b_solic_credito;

    SELECT valor_cuota, fecha_venc_cuota 
      INTO v_valor_ultima_cuota, v_fecha_ultima_cuota
      FROM cuota_credito_cliente 
     WHERE nro_solic_credito = :b_solic_credito AND nro_cuota = v_nro_ultima_cuota;

    -- Obtención del tipo de crédito para definir la tasa 
    SELECT cod_credito INTO v_cod_credito
      FROM credito_cliente WHERE nro_solic_credito = :b_solic_credito;

    /* B. Lógica de Intereses: Selección de tasa según tipo de crédito  */
    IF v_cod_credito = 1 THEN -- Crédito Hipotecario
        IF :b_cant_postergada = 1 THEN v_interes_aplicar := 0; -- 1 cuota sin interés 
        ELSE v_interes_aplicar := 0.005; END IF; -- 2 cuotas con 0,5% 
    ELSIF v_cod_credito = 2 THEN -- Crédito de Consumo (1% interés) 
        v_interes_aplicar := 0.01;
    ELSIF v_cod_credito = 3 THEN -- Crédito Automotriz (2% interés)
        v_interes_aplicar := 0.02;
    END IF;

    /* C. Generación de Cuotas: Bucle para insertar las nuevas cuotas 
       postergadas con sus nuevas fechas y montos */
    FOR i IN 1..:b_cant_postergada LOOP
        -- Cálculo del nuevo monto en PL/SQL
        v_nuevo_valor_cuota := v_valor_ultima_cuota + (v_valor_ultima_cuota * v_interes_aplicar);
        
        INSERT INTO cuota_credito_cliente (
            nro_solic_credito, nro_cuota, fecha_venc_cuota, valor_cuota,
            fecha_pago_cuota, monto_pagado, saldo_por_pagar, cod_forma_pago
        ) VALUES (
            :b_solic_credito, 
            v_nro_ultima_cuota + i, 
            ADD_MONTHS(v_fecha_ultima_cuota, i), -- Mes siguiente correlativo 
            v_nuevo_valor_cuota,
            NULL, NULL, NULL, NULL -- Campos de pago deben ser NULOS 
        );
    END LOOP;

    /* D. Lógica de Condonación: Si el cliente tuvo >1 crédito el año anterior, 
       se libera del pago de la última cuota original */
    SELECT COUNT(*) INTO v_cant_creditos_prev
      FROM credito_cliente 
     WHERE nro_cliente = :b_nro_cliente 
       AND EXTRACT(YEAR FROM fecha_solic_cred) = v_anno_anterior;

    IF v_cant_creditos_prev > 1 THEN
        -- Actualización para marcar la cuota como pagada por beneficio 
        UPDATE cuota_credito_cliente 
           SET fecha_pago_cuota = fecha_venc_cuota,
               monto_pagado = valor_cuota,
               saldo_por_pagar = 0
         WHERE nro_solic_credito = :b_solic_credito AND nro_cuota = v_nro_ultima_cuota;
        
        DBMS_OUTPUT.PUT_LINE('BENEFICIO: Condonación aplicada a la cuota ' || v_nro_ultima_cuota);
    END IF;

    COMMIT; 
    DBMS_OUTPUT.PUT_LINE('Postergación exitosa para solicitud: ' || :b_solic_credito);

EXCEPTION
    WHEN OTHERS THEN
        ROLLBACK; -- Reversión en caso de error para integridad de datos
        DBMS_OUTPUT.PUT_LINE('Error crítico: ' || SQLERRM);
END;
/

/* Consulta de verificación final para el caso procesado */
SELECT nro_solic_credito, 
       nro_cuota, 
       fecha_venc_cuota, 
       valor_cuota, 
       monto_pagado
  FROM cuota_credito_cliente
 WHERE nro_solic_credito = 2004 
 ORDER BY nro_cuota DESC;
 
 -- Fin